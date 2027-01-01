# SPDX-License-Identifier: MIT
"""PyPy's app-level tests, one function a program, as dynamic code through Snakehead.

    python tests/pypy_apptests.py [-j N] [--engine vm,cpp] [--only FILE[::TEST],...] [--shard K/N]
                                  [--update] [--json FILE] [--markdown]
                                  [--skip-unfetched]     (a failed fetch passes, and says so)
    python tests/pypy_apptests.py --show FILE::TEST        (its program)

The files are apptest_*.py of the directories DIRS names, of github.com/pypy/pypy (MIT) at the commit
COMMIT names, fetched once into build/pypy_apptests/ (they are never committed). For each top-level
`def test*` the tool writes a program of its own: the module's definitions the test uses, the test,
a call of it; an `assert` becomes a check that prints a line where it does not hold, and
`raises(E, ...)` a try statement. It runs as dynamic code (`# snakehead: mode=python`, SPEC.md 3.2).

CPython 3.14 runs the same program first: a test that does not pass there (it is of PyPy's own
behaviour, or needs pytest), or uses __pypy__, is not counted. The rest run as tests/cpython_survey.py
runs CPython's own tests, whose machinery this shares: the reason of an error is noted, the statement
dropped and the program run again. So a test is one of `same`, `part`, `differs` (something runs and
gives another result, and nothing says so, or the engine dies with no message) or `rejected`.

tests/pypy_apptests_vm.status (and _cpp) holds what each gives (tests/ratchet.py);
docs/pypy-apptests.md has the table and the causes.
"""
from __future__ import annotations

import argparse
import ast
import collections
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import cpython_survey as survey
import ratchet
import shard
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
REPO = "https://github.com/pypy/pypy"
COMMIT = "3ce8ee955977343ff96902fdedbc5dad535d0f95"  # (branch py3.11)
DIRS = ["pypy/interpreter/test", "pypy/objspace/std/test", "pypy/objspace/test",
        "pypy/module/_collections/test", "pypy/module/itertools/test", "pypy/module/struct/test",
        "pypy/module/__builtin__/test"]
WORK = ROOT / "build" / "pypy_apptests"

Test = ast.FunctionDef | ast.AsyncFunctionDef


def fetch() -> Path:
    repo = WORK / COMMIT[:12]
    if not (repo / "done").exists():
        repo.mkdir(parents=True, exist_ok=True)

        def git(*args: str) -> None:
            subprocess.run(["git", "-C", str(repo), *args], check=True)
        git("init", "-q")
        git("sparse-checkout", "set", "--no-cone", "/LICENSE", "apptest_*.py")
        git("fetch", "-q", "--depth", "1", "--filter=blob:none", REPO, COMMIT)
        git("checkout", "-q", "FETCH_HEAD")
        (repo / "done").write_text("")
    return repo


# ---------------------------------------------------------------- pytest, rewritten

class Excluded(Exception):
    pass


def is_raises(f: ast.expr) -> bool:
    return ast.unparse(f) in ("raises", "pytest.raises")


class Rewrite(ast.NodeTransformer):
    """Asserts become checks, raises(...) try statements."""

    def __init__(self) -> None:
        self.n = 0
        self.info = False  # (the class that stands for pytest's ExceptionInfo is used)

    def visit_Assert(self, n: ast.Assert) -> object:
        return survey.stmts(f"if not (__t):\n    print('CHECK', {n.lineno}, 'assert')", t=n.test)

    def tried(self, exc: ast.expr, body: list[ast.stmt], line: int, info: str | None) -> list[ast.stmt]:
        self.n += 1
        e = f"_e{self.n}"
        keep: list[ast.stmt] = [ast.Pass()]
        pre: list[ast.stmt] = []
        if info:
            self.info = True
            pre = ast.parse(f"{info} = _Info()").body
            keep = ast.parse(f"{info}.value = {e}\n{info}.type = type({e})").body
        return pre + survey.stmts(f"try:\n    __body\nexcept __exc as {e}:\n    __keep\nelse:\n"
                                  f"    print('CHECK', {line}, 'did not raise')", body=body, exc=exc, keep=keep)

    def called(self, c: ast.Call) -> tuple[ast.expr, list[ast.stmt]]:
        """The exception and the statements of raises(E, f, *args), or of raises(E, "code")."""
        if len(c.args) < 2 or isinstance(c.args[0], ast.Starred):
            raise Excluded("a form of raises the tool has no plain form of")
        code = c.args[1]
        if isinstance(code, ast.Constant) and isinstance(code.value, str):
            try:
                return c.args[0], ast.parse(code.value.strip()).body
            except SyntaxError:
                raise Excluded("raises of code that does not parse") from None
        return c.args[0], [ast.Expr(ast.Call(code, c.args[2:], c.keywords))]

    def block(self, body: list[ast.stmt]) -> list[ast.stmt]:
        out: list[ast.stmt] = []
        for s in body:
            r = self.visit(s)
            out += r if isinstance(r, list) else [r] if r is not None else []
        return out or [ast.Pass()]

    def visit_With(self, n: ast.With) -> object:
        c = n.items[0].context_expr
        if len(n.items) == 1 and isinstance(c, ast.Call) and is_raises(c.func):
            bound = n.items[0].optional_vars
            if len(c.args) != 1 or (bound is not None and not isinstance(bound, ast.Name)):
                raise Excluded("a form of raises the tool has no plain form of")
            return self.tried(c.args[0], self.block(n.body), n.lineno,
                              bound.id if isinstance(bound, ast.Name) else None)
        return self.generic_visit(n)

    def visit_Expr(self, n: ast.Expr) -> object:
        c = n.value
        if isinstance(c, ast.Call) and is_raises(c.func):
            exc, body = self.called(c)
            return self.tried(exc, self.block(body), n.lineno, None)
        return self.generic_visit(n)

    def visit_Assign(self, n: ast.Assign) -> object:
        c = n.value
        if isinstance(c, ast.Call) and is_raises(c.func) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name):
            exc, body = self.called(c)
            return self.tried(exc, self.block(body), n.lineno, n.targets[0].id)
        return self.generic_visit(n)


INFO = "class _Info:\n    pass"
SKIP = "def skip(*args):\n    print('SKIP')\n    raise SystemExit(0)"


def make_unit(rel: str, tree: ast.Module, fn: Test) -> survey.Unit:
    u = survey.Unit(rel, "", fn.name)
    u.id = f"{rel}::{fn.name}"
    defs: dict[str, list[ast.stmt]] = {}
    for s in tree.body:
        if isinstance(s, (ast.Import, ast.ImportFrom)):
            if isinstance(s, ast.ImportFrom) and s.module == "pytest" or \
                    isinstance(s, ast.Import) and s.names[0].name in ("pytest", "py"):
                continue
        for name in survey.bound_names(s):
            defs.setdefault(name, []).append(s)
    try:
        if fn.args.args or fn.args.kwonlyargs or fn.args.vararg:
            raise Excluded("takes a fixture")
        if fn.decorator_list:
            raise Excluded("is decorated (skipped, parametrized)")
        need: dict[int, ast.stmt] = {id(fn): fn}
        work: list[ast.stmt] = [fn]
        while work:
            for name in survey.free_names([work.pop()]):
                for d in defs.get(name, []):
                    if id(d) not in need:
                        need[id(d)] = d
                        work.append(d)
        r = Rewrite()
        order = {id(s): i for i, s in enumerate(tree.body)}
        body = r.block([survey.clone(need[k]) for k in sorted(need, key=lambda k: order[k])])  # type: ignore[misc]
        names = survey.free_names(list(body))
        head = ast.parse(INFO).body if r.info else []
        if "skip" in names and "skip" not in defs:
            head += ast.parse(SKIP).body
        u.body = [*head, *body, *ast.parse(f"{fn.name}()\nprint('done')").body]
        text = u.text(True)
        if "__pypy__" in text or "_pypy" in text:
            raise Excluded("uses __pypy__")
        compile(text, rel, "exec")
    except Excluded as e:
        u.excluded = str(e)
    except SyntaxError:
        u.excluded = "not a Python 3.14 program once rewritten"
    return u


class Dynamic:
    """A unit whose program is dynamic code from the first try."""

    def __init__(self, u: survey.Unit):
        self.unit = u
        self.id, self.module, self.excluded, self.body = u.id, u.module, u.excluded, u.body
        self.invalid = u.invalid

    def text(self, dynamic: bool, body: list[ast.stmt] | None = None) -> str:
        return self.unit.text(True, body)


def units(only: list[str]) -> tuple[list[survey.Unit], dict[str, str]]:
    """The tests, and the files that are no Python 3.14."""
    repo = fetch()
    out, broken = [], {}
    for d in DIRS:
        for path in sorted((repo / d).glob("apptest_*.py")):
            rel = f"{d}/{path.name}"
            try:
                tree = ast.parse(path.read_text(encoding="utf-8"))
            except (SyntaxError, UnicodeDecodeError) as e:
                broken[rel] = str(e)
                continue
            seen: set[str] = set()
            for s in tree.body:
                if isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef)) and s.name.startswith("test"):
                    x = f"{rel}::{s.name}"
                    if s.name not in seen and (not only or any(x == o or rel.endswith(o) or x.endswith("/" + o)
                                                               for o in only)):
                        out.append(make_unit(rel, tree, s))
                    seen.add(s.name)
    return out, broken


# ---------------------------------------------------------------- running and reporting

def run(u: survey.Unit, engines: list[survey.Engine], cpython: survey.Engine, worker: Path) -> dict[str, object]:
    if u.excluded:
        return {"id": u.id, "module": u.module, "status": "excluded", "why": u.excluded}
    py = cpython.run(u.text(True), worker)
    if "SKIP" in py[1].splitlines():
        return {"id": u.id, "module": u.module, "status": "excluded", "why": "skips itself"}
    r = survey.survey(Dynamic(u), engines, cpython, worker)  # type: ignore[arg-type]
    for e in engines:
        got = r.get(e.name)
        if not isinstance(got, dict):
            continue
        # (the survey's first try, of a typed module, is here the same dynamic program: what it
        # noted of it is noted again by the run that drops statements)
        reasons = [x for x in got["reasons"] if x["kind"] != "typed"]
        if got["status"] == "differs" and not any(x["kind"] == "result" for x in reasons):
            got["status"] = "part" if reasons else "same"
        got["reasons"] = reasons
        # (a program that dies without a word, a crash of the engine, is the worst a test gives)
        if any(x["kind"] == "run" and not x["why"] for x in reasons):
            got["status"] = "differs"
    return r


STATUSES = ["same", "part", "differs", "rejected"]


def markdown(results: list[dict[str, object]], engine: str) -> str:
    by: dict[str, collections.Counter[str]] = collections.defaultdict(collections.Counter)
    for r in results:
        got = r.get(engine)
        by[str(r["module"])][got["status"] if isinstance(got, dict) else "not counted"] += 1
    cols = [*STATUSES, "not counted"]
    out = ["| file | tests | " + " | ".join(cols) + " |", "|---|" + "--:|" * (len(cols) + 1)]
    total: collections.Counter[str] = collections.Counter()
    for name, c in sorted(by.items()):
        total += c
        out.append(f"| {name.removeprefix('pypy/')} | {sum(c.values())} | " + " | ".join(str(c[k]) for k in cols) + " |")
    out.append(f"| **total** | {sum(total.values())} | " + " | ".join(str(total[k]) for k in cols) + " |")
    return "\n".join(out)


HEADER = f"""PyPy's app-level tests ({REPO}, {COMMIT}), each as a dynamic program.
Written by python tests/pypy_apptests.py --update."""


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("-j", type=int, default=4)
    ap.add_argument("--engine", default="vm")
    ap.add_argument("--only", default="")
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--json", type=Path)
    ap.add_argument("--markdown", action="store_true")
    ap.add_argument("--show")
    ap.add_argument("--skip-unfetched", action="store_true")
    shard.add_option(ap)
    args = ap.parse_args()
    require_oracle("tests/pypy_apptests.py")
    try:
        fetch()
    except subprocess.CalledProcessError as failed:
        if not args.skip_unfetched:
            raise
        print(f"tests/pypy_apptests.py: SKIPPED, the fetch failed: {failed}", file=sys.stderr)
        return 0
    if args.show:
        found, _ = units([args.show])
        for u in found:
            print(f"# {u.id} {u.excluded}\n{u.text(True)}")
        return 0
    only = [x for x in args.only.split(",") if x]
    found, broken = units(only)
    found = args.shard.of(found)
    if "vm" in args.engine.split(","):  # (shvm, or what of it is out of date)
        subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], check=True, stdout=subprocess.DEVNULL)
    engines = [survey.Engine(e) for e in args.engine.split(",")]
    cpython = survey.Engine("cpython")
    results: list[dict[str, object]] = []
    workers = [WORK / "work" / str(i) for i in range(args.j)]
    for w in workers:
        w.mkdir(parents=True, exist_ok=True)

    def part(i: int) -> list[tuple[int, dict[str, object]]]:
        return [(k, run(found[k], engines, cpython, workers[i])) for k in range(i, len(found), args.j)]
    with ThreadPoolExecutor(args.j) as ex:
        results = [r for _, r in sorted((x for p in ex.map(part, range(args.j)) for x in p), key=lambda x: x[0])]
    if args.json:
        args.json.write_text(json.dumps(results, indent=1), encoding="utf-8")
    for name, why in broken.items():
        print(f"{name}: not Python 3.14: {why}", file=sys.stderr)
    faults = 0
    complete = not only and args.shard.n == 1
    for e in engines:
        if args.markdown:
            print(markdown(results, e.name))
        c = collections.Counter(r[e.name]["status"] if isinstance(r.get(e.name), dict) else "not counted"  # type: ignore[index]
                                for r in results)
        print(f"{e.name}: {len(results)} tests: " + ", ".join(f"{k} {v}" for k, v in sorted(c.items())), file=sys.stderr)
        got: dict[ratchet.Key, str | None] = {}
        for r in results:
            rel, name = str(r["id"]).split("::")
            one = r.get(e.name)
            got[rel.removeprefix("pypy/"), name] = one["status"] if isinstance(one, dict) else None
        faults += ratchet.check(ROOT / "tests" / f"pypy_apptests_{e.name}.status", HEADER, got, complete, args.update)
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
