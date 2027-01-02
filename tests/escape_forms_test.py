# SPDX-License-Identifier: MIT
"""The escape analysis (compiler/ocaml/src/semantic/escape.ml), against CPython, on every way to hand an object on.

    python tests/escape_forms_test.py [--update] [--build [--release] [--cc CC]] [--programs [--shard K/N]] [--formal PATH] [--jobs N] [--snakehead PATH] [--python PATH]

tests/escape_forms.py has a form for each of them: a call of each kind, each operator and special method, a store,
a return, a narrowed read. Each makes one program where what is handed the object keeps it and one where it only reads
it. An object that `snakehead check --report=escapes` puts in its function's frame must be held by nothing once
that function has returned: tests/escape_oracle.py asks CPython, so that no luck with what stands
there later is needed. Where each form's objects live is tests/escape_forms.txt, with the forms the compiler does not take yet
(--update writes it): an object that is only read and moves to the heap shows there too.

Every kind of expression and statement of the HIR that has an operand (compiler/ocaml/src/hirjson/write.ml) must be handed an
object by some form, or stand in NO_OBJECT with why: a new one fails this test until it has a form.

--build also builds all forms as one program, with objects in frames built over ones (SNAKEHEAD_POISON_FRAMES), and
compares what it prints with CPython's; --formal PATH has snakehead-formal check that program; --programs asks the oracle about the programs of tests/cases,
tests/infer, tests/corpus and tests/escapes too.
"""
from __future__ import annotations

import argparse
import ast
import json
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard
from escape_forms import FORMS, HEAD
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
PINNED = ROOT / "tests" / "escape_forms.txt"

# The kinds of HIR node with an operand that is never an object of a class
NO_OBJECT = {
    "arith": "numbers and text: a class's operator is a call, a value's an operator",
    "neg": "numbers, as arith", "aug_local": "numbers and text: an object's += is a call and an assignment",
    "to_float": "an int", "widen": "an int of a fixed width",
    "not": "a bool: an object is tested by a truth, or by its __bool__'s call", "and": "bools, as not", "or": "bools, as not",
    "if": "a bool, as not", "while": "a bool, as not",
    "for_range": "ints", "for_list": "a list, or what the loop's iter() gives", "for_iter": "a generator",
    "yield_from": "a generator", "await": "a coroutine", "unpack": "a tuple or a list",
    "operator": "no longer made: an operator of a class held by value is its method's call",
    "chain": "numbers, text and containers: one of objects is dynamic code's, its comparisons two at a time",
}

# taken alone, but not beside the others, whose subclasses of N have an == of their own
ALONE = {"value_equal", "text_format_optional"}   # (the second: not taken in one program with text_format_own, a class below N with a __format__)
# Forms of dynamic code left out of what --build builds and compares
NOT_BUILT = {
    "function_protocol": "a Protocol's table of attributes makes an object of an abstract class: the C++ does not compile",
    "protocol_narrowed": "as function_protocol",
    "thread_method": "an Any given as a Callable is not in the C++ yet, as the compiler says",
}


class Untyped(ast.NodeTransformer):
    """A program without its hints, but a dataclass's fields, as dynamic code."""

    def visit_FunctionDef(self, f: ast.FunctionDef) -> ast.FunctionDef:
        self.generic_visit(f)
        f.returns, f.type_params = None, []
        for a in [*f.args.args, *f.args.kwonlyargs, *[x for x in (f.args.vararg, f.args.kwarg) if x]]:
            a.annotation = None
        return f

    def visit_ClassDef(self, c: ast.ClassDef) -> ast.ClassDef:
        c.body = [x if isinstance(x, ast.AnnAssign) else self.visit(x) for x in c.body]
        return c

    def visit_AnnAssign(self, a: ast.AnnAssign) -> ast.stmt:
        return ast.copy_location(ast.Assign([a.target], a.value), a) if a.value else ast.copy_location(ast.Pass(), a)


def dynamic(text: str) -> str:
    return "# snakehead: mode=python\n" + ast.unparse(ast.fix_missing_locations(Untyped().visit(ast.parse(text)))) + "\n"


def program(name: str, act: str) -> str:
    """The definitions of a form, its `@ x` made the act."""
    text = FORMS[name].replace("§", f"_{name}_{act}" if "@" in FORMS[name] else f"_{name}")
    return re.sub(r"@ (.*)", r"KEPT.append(\1)" if act == "keeps" else r"SEEN.append(\1.n)", text)


def calls(name: str, act: str) -> str:
    """What main() does with it: two objects, other frames where theirs were, then what is left of them."""
    text = program(name, act)
    use, result = re.findall(r"^def (use_\w+)\(k: int\) -> (.+):$", text, re.M)[0]
    shown = {"int": "{}", "N": "{}.n", "list[N]": "[o.n for o in {}]", "tuple[int, N]": "{}[1].n"}[result]
    after = "".join(f"    {f}()\n" for f in re.findall(r"^def (after_\w+)\(", text, re.M))
    a, b = f"a_{name}_{act}", f"b_{name}_{act}"
    return (f"    {a} = {use}(10)\n    {b} = {use}(20)\n    fill(3)\n{after}"
            f"    print({shown.format(a)}, {shown.format(b)})\n    show(\"{name} {act}\")\n")


def whole(forms: list[tuple[str, str]]) -> str:
    # (a function for each: clang needs memory by the square of a function's calls)
    runs = "".join(f"\n\ndef run_{n}_{a}() -> None:\n{calls(n, a)}" for n, a in forms)
    return HEAD + "".join(program(n, a) for n, a in forms) + runs + "\n\ndef main() -> None:\n" + "".join(f"    run_{n}_{a}()\n" for n, a in forms) + "\n\nmain()\n"


def env(python_only: bool = True) -> dict[str, str]:
    return {**os.environ, "PYTHONHASHSEED": "0", "SNAKEHEAD_HASH_SEED": "0", **({"PYTHONPATH": str(ROOT / "cpython-compat")} if python_only else {})}


def held(python: str, f: Path, sites: str) -> tuple[list[str], str]:
    """What the oracle finds of the frame sites, and its count."""
    r = subprocess.run([python, str(ROOT / "tests" / "escape_oracle.py"), str(f)], input=sites, capture_output=True, text=True, env=env(), timeout=300, cwd=f.parent)
    lines = r.stdout.splitlines()
    if not lines or not lines[-1].startswith("watched: "):
        return [f"the oracle died (exit {r.returncode}): {r.stderr}"], ""
    return lines[:-1], lines[-1]


def operands(node: object, found: set[str], of_class: set[int]) -> bool:
    """Whether the node is an expression that gives an object ([of_class]: the types' numbers), or a part or a
    list with one in it; and the kinds of node that have one as an operand."""
    if isinstance(node, list):
        return any([operands(x, found, of_class) for x in node])
    if not isinstance(node, dict):
        return False
    inside = any([operands(v, found, of_class) for v in node.values()])
    if "loc" not in node:   # (a part: an f-string's, a *args item)
        return inside
    if "k" in node and inside:
        found.add(str(node["k"]))
    return "k" in node and node.get("type") in of_class


def kinds() -> set[str]:
    """The kinds of expression and statement with an operand, as write.ml writes them."""
    text = (ROOT / "compiler" / "ocaml" / "src" / "hirjson" / "write.ml").read_text(encoding="utf-8")
    out: set[str] = set()
    for start in ("and expr w", "and stmt w"):
        i = text.index(start)
        part = text[i:text.index("\nand ", i + 5) if "\nand " in text[i + 5:] else len(text)]
        out |= {m[1] for m in re.finditer(r'node "(\w+)" \[(.*?)\]', part, re.S) if re.search(r"\bexprs?\b|\bfpart\b", m[2])}
    return out


def of_programs(snakehead: Path, python: str, part: shard.Shard, jobs: int) -> int:
    """The tests' own programs, asked of the oracle; how many places it finds wrong."""
    failed = 0

    def claims(f: Path) -> tuple[list[str], str]:
        c = subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", "--report=escapes", str(f)], capture_output=True, text=True)
        try:
            bad, n = held(python, f, c.stdout)
        except subprocess.TimeoutExpired:
            return [], "timeout"
        return [f"{f.relative_to(ROOT).as_posix()}:{b}" for b in bad], n
    files = part.of([f for d in ("cases", "infer", "corpus", "escapes") for f in sorted((ROOT / "tests" / d).glob("*.py"))])
    seen = objects = sites = slow = 0
    with ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(claims, files))
    for bad, n in results:
        for b in bad:
            print(f"FAIL {b}")
            failed += 1
        slow += n == "timeout"
        if m := re.match(r"watched: (\d+) objects at (\d+) of (\d+) sites", n):
            objects, seen, sites = objects + int(m[1]), seen + int(m[2]), sites + int(m[3])
    print(f"{len(files)} programs ({slow} too slow): {objects} objects watched, at {seen} of the {sites} sites in a frame")
    return failed


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--cc", default="clang")
    ap.add_argument("--formal", type=Path)
    ap.add_argument("--programs", action="store_true")
    shard.add_option(ap)   # (of --programs' files; the forms are the first part's)
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    args = ap.parse_args()
    args.snakehead = args.snakehead.resolve()
    require_oracle(args.python)
    failed = of_programs(args.snakehead, args.python, args.shard, args.jobs) if args.programs else 0
    if args.shard.k > 1:
        return 1 if failed else 0
    forms = [(n, a) for n in FORMS for a in (("keeps", "reads") if "@" in FORMS[n] else ("does",))]
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(args.jobs) as pool:
        def one(form: tuple[str, str], untyped: bool) -> tuple[str, list[str], set[str]]:
            """What is pinned of a form, what fails, and the kinds of node it hands an object to."""
            name, act = form
            text = dynamic(whole([form])) if untyped else whole([form])
            title = f"{name} {act} (dynamic)" if untyped else f"{name} {act}"
            f = Path(tmp) / f"{name}_{act}{'_dynamic' if untyped else ''}.py"
            f.write_text(text, encoding="utf-8", newline="\n")
            c = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", "--report=escapes", f.name], capture_output=True, text=True, cwd=tmp)
            if c.returncode != 0:
                e = re.search(r": error: (.*)", c.stderr)
                return f"{title}: not taken: {e[1] if e else c.stderr}\n", [], set()
            own = len((dynamic(HEAD) if untyped else HEAD).splitlines())
            pinned = "".join(f"{title}: {m[2]}\n" for m in re.finditer(rf"^{f.stem}\.py:(\d+):\d+ (.*)$", c.stdout, re.M) if int(m[1]) > own)
            bad, _ = held(args.python, f, c.stdout)
            hir = json.loads(subprocess.run([str(args.snakehead), "emit", "hir", f.name], capture_output=True, text=True, cwd=tmp, check=True).stdout)
            of_class = {i for i, t in enumerate(hir["types"]) if t["k"] in ("class", "optional", "union", "any")}
            found: set[str] = set()
            operands([hir[part] for part in ("functions", "methods")], found, of_class)
            return pinned, [f"{title}: {b}" for b in bad], found

        # (what stands before every form has to be taken, or no form is)
        for text in (HEAD, dynamic(HEAD)):
            f = Path(tmp) / "head.py"
            f.write_text(text, encoding="utf-8", newline="\n")
            c = subprocess.run([str(args.snakehead), "check", "-X", "no-ast-compare", f.name], capture_output=True, text=True, cwd=tmp)
            if c.returncode != 0:
                print(f"FAIL the forms' own head\n{c.stderr}")
                return 1
        typed = list(pool.map(lambda f: one(f, False), forms))
        untyped = list(pool.map(lambda f: one(f, True), forms))
        results = typed + untyped
        got = "".join(p for p, _, _ in results)
        for _, bad, _ in results:
            for b in bad:
                print(f"FAIL {b}")
                failed += 1
        found = set().union(*(k for _, _, k in results))
        if none := sorted(kinds() - found - NO_OBJECT.keys()):
            print(f"FAIL no form hands an object to these kinds of the HIR: {', '.join(none)}. Add one to tests/escape_forms.py, or say why none can to NO_OBJECT")
            failed += 1
        for k in sorted(NO_OBJECT.keys() & found):
            print(f"FAIL a form hands an object to a `{k}`: no more of NO_OBJECT")
            failed += 1
        if args.update:
            PINNED.write_text(got, encoding="utf-8", newline="\n")
        elif got != (was := PINNED.read_text(encoding="utf-8")):
            a, b = set(was.splitlines()), set(got.splitlines())
            print("FAIL where the forms' objects live is not tests/escape_forms.txt's (--update writes it)\n" + "\n".join([f"- {x}" for x in sorted(a - b)] + [f"+ {x}" for x in sorted(b - a)]))
            failed += 1
        kept = [[f for f, (p, _, _) in zip(forms, rs) if ": not taken: " not in p and f[0] not in (NOT_BUILT if rs is untyped else ALONE)] for rs in (typed, untyped)]
        print(f"{len(FORMS)} forms: {len(kept[0])} programs, and {len(kept[1])} of dynamic code; {got.count(': not taken: ')} not taken by the compiler; "
              f"{got.count(': frame')} sites in the frame, {got.count(': heap')} on the heap")
        wholes = [Path(tmp) / "escape_all.py", Path(tmp) / "escape_dynamic.py"]
        wholes[0].write_text(whole(kept[0]), encoding="utf-8", newline="\n")
        wholes[1].write_text(dynamic(whole(kept[1])), encoding="utf-8", newline="\n")
        for all_ in wholes if args.build else []:
            b = subprocess.run([str(args.snakehead), "build", str(all_), "--cc", args.cc, "--build-dir", str(Path(tmp) / all_.stem), *(["--release"] if args.release else [])],
                               capture_output=True, text=True, env={**env(False), "SNAKEHEAD_CLANG_FLAGS": "-DSNAKEHEAD_POISON_FRAMES"}, timeout=1800)
            if b.returncode != 0:
                print(f"FAIL {all_.stem} does not build\n{b.stderr[-3000:]}")
                failed += 1
            else:
                r = subprocess.run([b.stdout.strip().splitlines()[-1]], capture_output=True, text=True, timeout=300)
                p = subprocess.run([args.python, str(all_)], capture_output=True, text=True, env=env(), timeout=300)
                x, y = r.stdout.splitlines(), p.stdout.splitlines()
                for i, (u, v) in enumerate(zip(x + ["(end)"] * len(y), y)):
                    if u != v:
                        print(f"FAIL line {i + 1} of {all_.stem}: {u!r}, CPython {v!r}")
                        failed += 1
                if r.returncode != p.returncode or len(x) != len(y):
                    print(f"FAIL {all_.stem}: exit {r.returncode} after {len(x)} lines, CPython {p.returncode} after {len(y)}\n{r.stderr[-1500:]}{p.stderr[-1500:]}")
                    failed += 1
                print(f"{all_.stem} built: {len(x)} lines" + (" as CPython's" if x == y else ", not CPython's"))
        for all_ in wholes if args.formal else []:
            r = subprocess.run([str(args.formal.resolve()), "check", str(all_)], capture_output=True, text=True, timeout=600)
            for line in r.stdout.splitlines():
                if "REJECTED" in line or "RAISES" in line or "FRAME" in line or "not verified" in line:
                    print(f"FAIL snakehead-formal: {line}")
                    failed += 1
            print(r.stdout.splitlines()[-1] if r.stdout else r.stderr)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
