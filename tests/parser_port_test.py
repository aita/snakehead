# SPDX-License-Identifier: MIT
"""The port's parser (compiler/python/syntax/parse.py: the lexer, and the parser that polypact makes from
compiler/polypact/python.polypact) against the OCaml one (compiler/ocaml/src/syntax/parse.ml): a program's tree with its
places, or the error's place and text, must be the same (compiler/ocaml/tests/trees/trees.ml and
compiler/python/print_trees.py print them). The programs are lexer_test.py's (every .py file of the repository, its CASES,
damaged ones; --stdlib) and CASES below.

    python tests/parser_port_test.py                # the port under CPython
    python tests/parser_port_test.py --compiled     # and compiled by Snakehead (the release profile)
    python tests/parser_port_test.py --stdlib --damaged 20000
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import sysconfig
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import lexer_test

ROOT = Path(__file__).resolve().parent.parent

# What the grammar's actions refuse, and what few programs have
CASES = [
    b"f(a=1, b)", b"f(**a, b)", b"f(**a, *b)", b"f(*a, b, *c, d=1, **e, f=2)", b"f(x for x in y)", b"f(a, x for x in y)", b"class A(x for x in y): pass",
    b"def f(a, /, b, *, c, **d): pass", b"def f(*): pass", b"def f(*, **k): pass", b"def f(a=1, b): pass", b"def f(/, a): pass", b"def f(a, /, b, /): pass", b"def f(*a, *b): pass",
    b"def f(**k, a): pass", b"def f(a, *b, c=1, d, **e): pass", b"lambda a, b=1, *c, d, **e: a", b"lambda *: 1", b"lambda: (yield)", b"def f[T: int, U](x: T) -> U: pass",
    b"def f[*T](): pass", b"def f[**P](): pass", b"class A[T](B[T], metaclass=M): pass", b"type A = int | str", b"type A[T] = list[T]", b"type A.b = 1",
    b"1 = x", b"f() = x", b"a + b = c", b"(a, 1) = x", b"*a, b = x", b"[a, *b] = x", b"a = b = c", b"a = (yield) = c", b"None = 1", b"x if y else z = 1", b"'a' = 1", b"f'{a}' = 1",
    b"f() += 1", b"a, b += 1", b"(a) += 1", b"a.b += yield", b"a: int", b"(a): int = 1", b"a, b: int", b"[a]: int", b"1: int", b"a.b: int = 2", b"a[0]: int",
    b"del a, b.c, d[0]", b"del (a, [b])", b"del f()", b"del *a", b"del", b"for 1 in x: pass", b"for a, *b in c: pass\nelse: pass", b"for x in *a, b: pass", b"async for x in y: pass",
    b"with a as b, c as (d, e): pass", b"with (a as b, c): pass", b"with (a, b): pass", b"with (a) as b: pass", b"with a as 1: pass", b"async with a: pass", b"[x async for x in y]",
    b"try: pass", b"try: pass\nexcept: pass", b"try: pass\nexcept A as e: pass\nexcept (B, C): pass\nelse: pass\nfinally: pass", b"try: pass\nexcept* A: pass", b"try: pass\nexcept A, B: pass", b"try: pass\nexcept A, B as c: pass", b"try: pass\nexcept*: pass", b"try: pass\nexcept* (A, B) as c: pass\nexcept* C, D,: pass", b"try: pass\nexcept A: pass\nexcept* B: pass", b"try: pass\nexcept* B: pass\nexcept: pass",
    b"'a' b'b'", b"'a' f'{b}' 'c' f'd'", b"b'a' f'{b}'", b"b'a' b'c'", b"'' f'' ''", b"f'{a}{b!r:>{c}}' 'x'", b"f'{a b}'", b"f'{a b}' $", b"f'{*a, b}'", b"f'{yield}'", b"f'{x:{y z}}'",
    b"f'{a = !r:x}'", b"f'{lambda x: 1}'", b"f'{a:=5}' f'{(a:=5)}'", b"(a := 1)", b"a := 1", b"f(a := 1, b)", b"[a := 1, b]", b"x[a := 1, b]", b"x[1:2, ::3, ...]", b"x[*a]", b"x[:]",
    b"not a in b not in c is not d", b"a < b == c >= d != e", b"-a ** -b", b"~a @ b // c % d", b"a if b else c if d else e", b"a or b and not c or d", b"await a ** b", b"a = await b",
    b"return", b"return *a, b", b"yield", b"x = yield a, b", b"yield from a", b"raise", b"raise a from b", b"raise from b", b"assert a, b", b"assert", b"global a, b", b"nonlocal a", b"pass; pass;", b"pass;; pass",
    b"import a.b.c as d, e", b"import a as b.c", b"from . import a", b"from ...a.b import (c as d, e,)", b"from .... import *", b"from a import (b", b"from a import b,", b"from a import ()", b"from a import *, b",
    b"@a.b(c)\n@d\nclass A: pass", b"@a\nx = 1", b"@a\nasync def f(): pass", b"if a: pass\nelif b: pass\nelse: pass", b"while a: break\nelse: continue", b"else: pass", b"if a:\npass", b"  a\n b",
    b"match a, b:\n case [1, -2.5, 3+4j, 'a' 'b', None, True, a.b, _, *_]: pass\n case (x) | [y, *z] | {'a': 1, **r} | {}: pass\n case P(1, x=2) | Q() as q if q: pass\n",
    b"match a:\n case a.b(): pass\n case (): pass\n case (a,): pass\n case a, b: pass\n case *a, b: pass\n", b"match a:\n case P(x=1, 2): pass\n", b"match a:\n case f'x': pass\n", b"match a:\n case {**r, 'a': 1}: pass\n",
    b"match a:\n case 1 as _: pass\n", b"match a:\n case 1 + 2: pass\n", b"match a:\n pass\n", b"match a:\n case _:\n  x\n y\n", b"{**a, 'b': c}", b"{a, *b}", b"{*a}", b"{a: b, c}", b"{a: b for c in d if e if f}",
    b"{a for b in c for d in e}", b"(a for b in c)", b"(a, b for c in d)", b"[]", b"()", b"(,)", b"(a,)", b"(*a)", b"(*a,)", b"[*a, b,]", b"...", b"x = ...", b"a.b.c[d](e).f", b"a.1", b"a.if", b"print a",
    b"x = 1 2", b"x = (1", b"x = [1, 2", b"def f(:", b"class A\n", b"if a\n", b"x +", b"lambda", b"1.5j -0x1F 1e3" , b"((((((((((a))))))))))", b"a\n  b", b"@", b"\xe3\x81\x82", b"'\xe3\x81\x82' '\\ud800' b'\\xff'",
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--trees", type=Path, default=build / "tests" / "trees" / "trees.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--only-compiled", action="store_true", help="not under CPython")
    ap.add_argument("--stdlib", action="store_true", help="the files of this Python's library too")
    ap.add_argument("--damaged", type=int, default=2000, metavar="N", help="how many damaged programs")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "print_trees.py")
    ports = {} if args.only_compiled else {"cpython": [sys.executable, port]}
    if args.compiled or args.only_compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        ports["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    listed = subprocess.run(["git", "ls-files", "-z", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\0")
    paths = [ROOT / p for p in listed if p and (ROOT / p).is_file()]
    own = len(paths)
    if args.stdlib:
        paths += sorted(p for p in Path(sysconfig.get_path("stdlib")).rglob("*.py") if "site-packages" not in p.parts)
    sources = [(str(p), p.read_bytes()) for p in paths]
    sources += [(f"case {src!r}", src) for src in [*lexer_test.CASES, *CASES]]
    sources += [(f"damaged {i}", src) for i, src in enumerate(lexer_test.damaged(args.damaged, [s for _, s in sources[:own]]))]

    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        for i, (_, src) in enumerate(sources):
            (out / f"{i}.py").write_bytes(src)
            (out / f"{i}.text").write_text(src.decode("latin-1"), encoding="utf-8", newline="")
        jobs = max(1, os.cpu_count() or 1)

        def run(cmd: list[str], suffix: str, what: str, job: int) -> tuple[int, str]:
            """Every `jobs`-th program."""
            here = out / f"{what}.{job}.list"
            here.write_text("".join(f"{out / f'{i}.{suffix}'} {out / f'{i}.{what}'}\n" for i in range(job, len(sources), jobs)), encoding="utf-8")
            r = subprocess.run([*cmd, str(here)], capture_output=True, text=True, env=env)
            return (r.returncode, r.stdout + r.stderr[-3000:])

        for what, cmd, suffix in [("ocaml", [str(args.trees)], "py"), *((k, v, "text") for k, v in ports.items())]:
            with ThreadPoolExecutor(jobs) as pool:
                ends = list(pool.map(lambda job: run(cmd, suffix, what, job), range(jobs)))
            if any(code for code, _ in ends):
                ok = False
                print(f"FAIL {what}: " + "".join(text for code, text in ends if code))
            seconds = sum(float(text.split()[-2]) for code, text in ends if not code)
            print(f"{what}: {seconds:.2f} s of the lexer and the parser")
            if what == "ocaml":
                continue
            errors = differ = 0
            for i, (name, _) in enumerate(sources):
                want, got = (out / f"{i}.{x}" for x in ("ocaml", what))
                a = want.read_bytes() if want.exists() else b"(nothing)"
                b = got.read_bytes() if got.exists() else b"(nothing of the port)"
                if a == b:
                    errors += a.startswith(b"error ")
                    continue
                differ += 1
                if differ <= 20:
                    k = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                    print(f"FAIL {what}, {name}:\n  want {a[max(0, k - 40):k + 80]!r}\n  got  {b[max(0, k - 40):k + 80]!r}")
            ok &= differ == 0
            print(f"{what}: {len(sources) - differ} of {len(sources)} programs the same ({errors} errors), {differ} differ")
    print("parser: the same trees" if ok else "parser: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
