# SPDX-License-Identifier: MIT
"""Inference reusing instances across runs gives what whole-program restarts give (
decision 1).

Each inference run normally reuses the instances of the run before that read no record it
wrote (Implicit, "instances reused across runs"); SNAKEHEAD_INFER_RESTART=1 makes every run check
the whole program again. The normal mode also settles most records within a run, checking again only what
read them (Implicit, "records settled within a run"), which the other does not. Both modes run over:

- the programs of tests/infer: `snakehead check --report=types`, then `snakehead annotate` on a copy
  (the file it writes and the record, snakehead.hints), then `--report=types` again with that
  record present (the recorded hints inferred again);
- the corpus programs and tests/cases with their hints stripped (parameters, results, and
  annotated assignments inside functions): `--report=types`, whatever it gives, an error too;
- generated programs where each group of definitions settles four records.

The output (stdout, stderr and the exit code) must be the same in both modes. The test also
fails if no run reused anything (SNAKEHEAD_INFER_STATS=1 counts them), as it would then test
nothing.

    python tests/reuse_test.py [--snakehead PATH]
"""
from __future__ import annotations

import argparse
import ast
import os
import re
import shutil
import subprocess
import sys
import threading
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.setrecursionlimit(20_000)  # ast.unparse and NodeTransformer recurse through long chains of operators

ROOT = Path(__file__).resolve().parent.parent
STATS = re.compile(r"^inference: \d+ runs, \d+ instances, (\d+) reused(?:.*, (\d+) records settled within a run)?")


def run(cmd: list[str], cwd: Path, restart: bool) -> tuple[str, int, int]:
    """The command's output in one mode, without the statistics line; the instances reused, and the records settled within a run."""
    env = dict(os.environ)
    env["SNAKEHEAD_INFER_STATS"] = "1"
    env.pop("SNAKEHEAD_INFER_RESTART", None)
    if restart:
        env["SNAKEHEAD_INFER_RESTART"] = "1"
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=cwd, env=env)
    reused = settled = 0
    err = []
    for ln in r.stderr.splitlines():
        m = STATS.match(ln)
        if m:
            reused += int(m.group(1))
            settled += int(m.group(2) or 0)
        else:
            err.append(ln)
    return f"exit {r.returncode}\n{r.stdout}" + "\n".join(err), reused, settled


def strip_hints(src: str) -> str:
    """The program without the hints inference fills: those of functions, and annotated
    assignments inside them. Class-level and module-level declarations stay."""
    tree = ast.parse(src)

    class Strip(ast.NodeTransformer):
        def visit_FunctionDef(self, node: ast.FunctionDef) -> ast.AST:
            return self.strip(node)

        def visit_AsyncFunctionDef(self, node: ast.AsyncFunctionDef) -> ast.AST:
            return self.strip(node)

        def strip(self, node: ast.FunctionDef | ast.AsyncFunctionDef) -> ast.AST:
            a = node.args
            for x in a.posonlyargs + a.args + a.kwonlyargs + [v for v in (a.vararg, a.kwarg) if v]:
                x.annotation = None
            node.returns = None
            node.body = [self.local(s) for s in node.body]
            self.generic_visit(node)
            return node

        def local(self, s: ast.stmt) -> ast.stmt:
            if isinstance(s, ast.AnnAssign) and s.value is not None:
                return ast.copy_location(ast.Assign(targets=[s.target], value=s.value), s)
            for field in ("body", "orelse", "finalbody"):
                if isinstance(getattr(s, field, None), list):
                    setattr(s, field, [self.local(x) for x in getattr(s, field)])
            if isinstance(s, ast.Try):
                for h in s.handlers:
                    h.body = [self.local(x) for x in h.body]
            return s

    return ast.unparse(ast.fix_missing_locations(Strip().visit(tree))) + "\n"


def generated(groups: int) -> str:
    """A program whose every group settles four records: a list field, a None field, a
    partial local, a recursion (the timing programs)."""
    out = ['"""Generated: inference reuse."""\n']
    for g in range(groups):
        out.append(f'''

class Bag{g}:
    def __init__(self, name):
        self.name = name
        self.items = []
        self.best = None

    def add(self, x):
        self.items.append(x)
        if self.best is None or x > self.best:
            self.best = x

    def total(self):
        t = 0
        for x in self.items:
            t += x
        return t


def fact{g}(n):
    if n <= 1:
        return 1
    return n * fact{g}(n - 1)


def squares{g}(k):
    out = []
    for i in range(k):
        out.append(i * i + {g})
    return out


def run{g}(k):
    b = Bag{g}("bag{g}")
    for v in squares{g}(k):
        b.add(v)
    b.add(fact{g}(5))
    if b.best is not None:
        return b.total() + b.best
    return b.total()
''')
    out.append("\n\ndef main():\n    s = 0\n" + "".join(f"    s += run{g}(4)\n" for g in range(groups)))
    out.append('    print(s)\n\n\nif __name__ == "__main__":\n    main()\n')
    return "".join(out)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("-j", type=int, default=os.cpu_count() or 1, metavar="J", help="programs at once (default: the processors)")
    args = ap.parse_args()
    snakehead = str(args.snakehead.resolve())
    failed = 0
    total = 0
    inferred = 0
    reused = 0
    settled = 0

    def same(what: str, cmd: list[str], cwd_a: Path, cwd_b: Path | None = None) -> bool:
        nonlocal failed, total, inferred, reused, settled
        a, n, k = run(cmd, cwd_a, restart=False)
        b, _, _ = run(cmd, cwd_b or cwd_a, restart=True)
        with lock:
            total += 1
            reused += n
            settled += k
            if a.startswith("exit 0"):
                inferred += 1
            if a != b:
                print(f"FAIL {what}: reuse and restarts differ\n--- reuse\n{a}\n--- restarts\n{b}")
                failed += 1
        return a == b

    lock = threading.Lock()
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(args.j) as pool:
        t = Path(tmp)
        # the programs of tests/infer, then annotate and the record
        def written(p: Path) -> None:
            nonlocal failed
            same(p.name, [snakehead, "check", "-X", "no-ast-compare", "--report=types", str(p)], ROOT)
            da, db = t / "a" / p.stem, t / "b" / p.stem
            for d in (da, db):
                d.mkdir(parents=True)
                shutil.copy(p, d / p.name)
            if same(f"annotate {p.name}", [snakehead, "annotate", p.name], da, db):
                for f in (p.name, "snakehead.hints"):
                    fa, fb = da / f, db / f
                    if (fa.read_bytes() if fa.exists() else None) != (fb.read_bytes() if fb.exists() else None):
                        with lock:
                            print(f"FAIL annotate {p.name}: {f} differs between reuse and restarts")
                            failed += 1
                same(f"{p.name} with its record", [snakehead, "check", "-X", "no-ast-compare", "--report=types", p.name], da, db)
        list(pool.map(written, sorted((ROOT / "tests" / "infer").glob("*.py"))))

        # corpus programs and tests/cases without their hints
        stripped = t / "stripped"
        stripped.mkdir()
        programs = sorted((ROOT / "tests" / "corpus").glob("*.py")) + sorted((ROOT / "tests" / "cases").glob("*.py"))

        def unhinted(p: Path) -> None:
            try:
                src = strip_hints(p.read_text(encoding="utf-8"))
            except SyntaxError:
                return
            q = stripped / f"{p.parent.name}_{p.name}"
            q.write_text(src, encoding="utf-8")
            same(f"{p.relative_to(ROOT).as_posix()} without hints", [snakehead, "check", "-X", "no-ast-compare", "--report=types", q.name], stripped)
        list(pool.map(unhinted, programs))

        # generated programs
        for groups in (1, 3, 8):
            q = t / f"generated{groups}.py"
            q.write_text(generated(groups), encoding="utf-8")
            same(f"generated, {groups} groups", [snakehead, "check", "-X", "no-ast-compare", "--report=types", q.name], t)
    if reused == 0 or settled == 0:
        print(f"FAIL {reused} instances reused, {settled} records settled within a run: one of the two is not compared")
        failed += 1
    print(f"{total - failed} of {total} programs infer the same with reuse and with restarts "
          f"({inferred} inferred, the others stopped at the same error; {reused} instances reused, {settled} records settled within a run)")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
