# SPDX-License-Identifier: MIT
"""The port of the passes over the syntax tree that run right after the parse (compiler/python/syntax/cpython_warnings.py, walrus.py,
suspend.py, ctxmgr.py, threads.py, decorate.py, mangle.py, own_member.py, dynamic.py) against the OCaml ones (compiler/ocaml/src/syntax, semantic/dynamic.ml): of each program's tree, which the OCaml
parser makes, each pass must give the same tree, every place included, or the same error at the same place
(compiler/ocaml/tests/syntax_passes/passes.ml and compiler/python/print_passes.py write them). The programs are those of
tests/lexer_test.py that parse, and CASES below.

    python tests/syntax_passes_test.py                # the port under CPython
    python tests/syntax_passes_test.py --compiled     # and compiled by Snakehead (the release profile)
    python tests/syntax_passes_test.py --stdlib --damaged 20000
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import sysconfig
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from decorator_cases import CACHES, DECORATORS
from dynamic_cases import DYNAMIC
from lexer_test import damaged

ROOT = Path(__file__).resolve().parent.parent

# Expressions with a suspension, put into each statement of STATEMENTS (S: the expression)
SUSPENSIONS = [
    "(yield)", "(yield a.b)", "(yield from g(a.b))", "(await f(a.b))", "(await f(await g(x)))", "f(a.b, await g(), h())", "o.m(a.b, k=(yield 1), j=c.d)",
    "a.b + (yield 1) * c.d", "(yield a.b) + (yield c.d)", "not (yield)", "(yield) and x", "x or (yield)", "x and (yield)", "(yield) if a.b else c", "a if b else (yield)", "a if (yield) else b",
    "a.b < (yield)", "a < b < (yield)", "(yield) < a.b < c.d", "[a.b, (yield), c.d]", "(a.b, *(yield), c.d)", "{a.b, (yield)}", "{a.b: (yield 1), c.d: (yield 2)}", "{**a, 'k': (yield)}",
    "a.b[(yield)]", "a.b[c.d:(yield):e.f]", "a[:(yield)]", "a[(yield 1):(yield 2)]", "(yield).x", "f'{a.b}x{(yield)!r:>{w}}{c.d}'", "f'{a:{(yield)}}'", "(n := (yield))", "f(n, (n := g(a.b)), (yield), n)",
    "f(lambda: n, (n := 1), (yield))", "f(n, [n], -1, 'x', (n := 1), (yield))", "f(super(), super().x, (yield))", "[(yield) for x in y]", "lambda: (yield)", "f(*a.b, **(yield))",
    "f(operand_1, a.b, (yield), awaited_2, sent_1)", "f('operand_1', a.b, (yield))", "f('x.operand_1 + (', a.b, (yield))", "f('x.operand_1', a.b, (yield))", "f('lambda x: operand_1', a.b, (yield))", "f('[x for operand_1 in y]', a.b, (yield))", "f(' operand_1', a.b, (yield))", "f(operand_1.x, a.b, (yield))",
]
STATEMENTS = [
    "S", "x = S", "x = y.z = S", "x[S] = 1", "x, y = S", "x: int = S", "x.y: int = S", "x[S]: int = 1", "x += S", "x.y += S", "x[a.b] += S", "x[S] += 1", "x[a.b, c] += S",
    "return S", "if S:\n        S\n    else:\n        S", "while S:\n        S", "while S:\n        pass\n    else:\n        pass", "while x:\n        S\n    else:\n        S",
    "for x in S:\n        S\n    else:\n        S", "for x[S] in y:\n        pass", "with S:\n        S", "with a.b as c, S as d:\n        S", "with a.b as c[S]:\n        pass", "with S as x, y:\n        pass",
    "raise S", "raise a.b from S", "raise S from a.b", "assert S", "assert x, S", "assert S, x", "del x[S]", "try:\n        S\n    except S as sent_1:\n        S\n    finally:\n        S",
    "try:\n        S\n    except E:\n        S\n    else:\n        S", "match S:\n        case 1:\n            S", "def h():\n        S", "class C:\n        def h(self):\n            S\n        y = S",
    "global sent_1, awaited_1\n    S", "def awaited_1(): pass\n    S",
]
CONTEXT_MANAGERS = [
    *(f"from contextlib import contextmanager{more}\n{before}@{mark}\ndef f({params}) -> {result}:\n    {body}\n" for more, before, mark, params, result, body in (
        ("", "", "contextmanager", "a, b=1, *c, d, e=2, **g", "Iterator[int]", "'''doc'''\n    yield 1"), (" as cm", "", "cm", "a, /, b", "Generator[int, None, None]", "yield"),
        ("", "", "contextmanager", "", "Iterator[None]", "yield"), ("", "", "contextmanager", "", "t.Iterator[a.b]", "x = yield 1"), ("", "", "contextmanager", "", "Generator[int]", "yield 1"),
        ("", "", "contextmanager", "", "Generator[int, str, None]", "yield 1"), ("", "", "contextmanager", "", "Generator[int, a.b | None, list[x, 1]]", "yield 1"), ("", "", "contextmanager", "", "Generator[int, None]", "yield 1"),
        *(("", "", "contextmanager", "", hint, "yield 1") for hint in (
            "'Iterator[int]'", "Iterator['a.b | None']", "'Iterator[\\'a.b\\']'", "'Generator[int, \\'str\\', None]'", "'Iterator[int'", "'a \\\\ \u00e9\\t\\1\\\"'", "''", "'  Iterator[int]'")),
        ("", "", "contextmanager", "", "int", "yield 1"), ("", "", "contextmanager", "", "x()[int]", "yield 1"), ("", "", "contextmanager", "", "Iterable[int]", "yield 1"), ("", "", "contextmanager", "", "Iterator[int]", "pass"),
        ("", "@other\n", "contextmanager", "", "Iterator[int]", "yield 1"), ("", "_contextmanager_f = _contextmanager_f_2 = 1\n", "contextmanager", "", "Iterator[int]", "yield 1"),
        (", nullcontext", "", "contextmanager", "", "Iterator[int]", "with nullcontext(): yield 1"), ("", "'''doc'''\n", "contextmanager", "", "Iterator[int]", "yield from g()"),
        *(("", "", "contextmanager", "", "Iterator[int]", body) for body in (
            "try:\n        yield 1\n    finally:\n        x()", "try:\n        yield 1\n    finally:\n        return", "try:\n        yield 1\n    except E:\n        pass", "try:\n        yield 1\n    except E:\n        raise",
            "try:\n        yield 1\n    except E:\n        if x: return\n        raise", "try:\n        pass\n    except E:\n        yield 1", "with a: yield 1", "for x in y:\n        yield x", "try:\n        x()\n    except E: pass\n    yield",
            "try:\n        yield 1\n    except E:\n        raise\n    else:\n        try: yield 2\n        except F: pass", "def g(): yield 1\n    yield 2", "def g(): yield 1", "return (yield from g())", "x: int = yield 1",
            "@contextmanager\n    def g() -> Iterator[int]: yield 1\n    yield 2")))),
    "from contextlib import contextmanager\ndef f():\n    pass\n@contextmanager\ndef g(): yield\n", "from contextlib import contextmanager\n@contextmanager\nasync def g() -> Iterator[int]: yield\n",
    "from contextlib import contextmanager\nx = contextmanager(f) + contextmanager(g)\n", "from contextlib import contextmanager as c, suppress\n@x.y\n@c\ndef g() -> Iterator[int]: yield\n",
    "import contextlib\nimport contextlib as cl\nclass C:\n    @contextlib.contextmanager\n    def g(self, a, *, b) -> Iterator[int]: yield\n    @cl.contextmanager\n    def h() -> Iterator[int]: yield\n",
    "import contextlib\nif x:\n    @contextlib.contextmanager\n    def f() -> Iterator[int]: yield 1\nelse:\n    @contextlib.contextmanager\n    def f() -> Iterator[int]: yield 2\n",
    "import contextlib as c\nwith c.nullcontext(), c.nullcontext(1), x.nullcontext(): c.contextmanager\n", "def f():\n    from contextlib import nullcontext\n    return nullcontext()\n", "from contextlib import nullcontext\n",
    "from contextlib import contextmanager\n@contextmanager\ndef f() -> 'Iterator[int]': yield 1\n",
    *(f"from contextlib import contextmanager\n{s}\n" for s in (
        "@contextmanager\ndef f(x) -> Iterator[int]:\n    match x:\n        case 1: yield 1", "try: pass\nexcept E: pass\nfinally:\n    @contextmanager\n    def f(x) -> Iterator[int]: yield 1")),
    # two errors in one node of each kind: the one found first is reported
    *(f"import contextlib\ndef f():\n    {s.replace('A', 'contextlib.contextmanager').replace('B', 'contextlib.contextmanager')}\n" for s in (
        "A + B", "(A, B)", "A[B]", "A(B, k=A)", "A if B else A", "{A: B, B: A}", "[A for B.x in A if B]", "{A: B for x in A}", "A[A:B:A]", "f'{A:{B}}'", "(A < B < A)", "lambda x=A, *, y=B: A", "A.x[B] = A", "A.x += B",
        "A.x: A = B", "del A.x, B.x", "raise A from B", "assert A, B", "with A as B.x, A: B", "for A.x in B: A", "while A: B", "if A: B\n    else: A", "try: A\n    except B: A\n    else: B\n    finally: A",
        "match A:\n        case B.x if A: B\n        case A(B.x, k=A.y): B\n        case {A.x: B.y, B.z: A.w}: A", "@A\n    def g(x=A): B", "@(A or B)\n    class C(A, k=B): A", "return A, B", "x = [A, *B]", "(n := A)")),
]
THREADS = [f"{imports}\n{call}\n" for imports, name in (("from threading import Thread, Lock", "Thread"), ("import threading as t", "t.Thread"), ("'''doc'''\nfrom threading import *\nfrom m import g as f", "Thread"))
           for call in (c.replace("T(", name + "(") for c in (
               "T(target=f)", "T(target=f, args=())", "T(target=f, args=(1, x))", "T(target=o.m, args=(a.b, c()), name='n')", "T(target=lambda: 1)", "T(target=g())", "T(target=None)", "T()", "T(args=(1,))", "T(name='x')",
               "T(target=None, args=(1,))", "T(f)", "T(target=f, args=x)", "T(target=f, args=(*x,))", "T(target=f, daemon=True)", "T(target=f, kwargs={})", "T(target=f, context=c)", "T(**k)", "T(args=(1,), target=f)",
               "T(target=f, name=n(), args=(g(),))", "T(target=f, name=n, args=(g(),))", "T(target=f, name=n(), args=(g,))", "T(target=f, args=(1, 2, 3, 4, 5, 6))", "T(target=f, args=(1, 2, 3, 4, 5, 6, 7))",
               "x = [T(target=f, args=(i,)) for i in y], T(target=T(target=f))", "def h():\n    from threading import Thread as U\n    from n import p as f\n    T(target=f)\n    U(target=f)\n    U(target=q, args=(1,))",
               "class C:\n    def m(self):\n        import threading\n        threading.Thread(target=self.m, args=(1,))\n        T(target=f)\nif x: T(target=f)\nelse: T(target=f, args=(1, 2))", "f(T(1), T(2))", "{T(1): T(2)}"))]
# a decorator that sets variables or calls something before its wrapper, on a function (one, or two in a stack) or a method
STATES = ["n = 0", "n: int = k", "kept: dict[str, R] = {}", "kept: dict[str, 'R'] = {}", "log(f.__name__, end='')", "log(f)", "n: int", "n = m = 0", "n = [x for x in y]", "n = lambda: 1", "f = 1", "args = 1",
          "if k: n = 0", "n = 0\n        kept: dict[str, R] = {}"]
CALLED = "return f(*args, **kwargs)"
WRAPPERS = [[CALLED], ["nonlocal n", "n += 1", CALLED], ["nonlocal n, kept", CALLED], ["n = 1", CALLED], ["def g() -> None:", "    nonlocal n", "    n = 2", "g()", CALLED], ["def g(n: int) -> None: pass", CALLED],
            ["try: " + CALLED, "except E as n: raise"], ["print(n, kept)", CALLED], ["nonlocal z", CALLED]]
DECORATED = ["@d(1)\ndef h(x: int) -> str: return ''\n", "@d(1)\n@d(k=2)\ndef h(n: int) -> None: print(n)\n", "class C:\n    @d(1)\n    def m(self, x: int) -> list[int]: return []\n"]
KEPT = [
    "from collections.abc import Callable\nfrom functools import wraps\ndef d(k: int) -> Callable[[Callable[P, R]], Callable[P, R]]:\n    def a[**P, R](f: Callable[P, R]) -> Callable[P, R]:\n"
    f"        {state}\n        @wraps(f)\n        def w(*args: P.args, **kwargs: P.kwargs) -> R:\n" + "".join(f"            {line}\n" for line in body) + f"        return w\n    return a\n{used}"
    for state in STATES for body in WRAPPERS for used in DECORATED]
KEPT += [k.replace("a[**P, R]", "a").replace("Callable[P, R]", "Callable[[int], int]").replace("*args: P.args, **kwargs: P.kwargs) -> R", "x: int) -> int").replace("*args, **kwargs", "x") for k in KEPT]

CASES = [*CONTEXT_MANAGERS, *THREADS, *DECORATORS, *KEPT, *CACHES, *DYNAMIC] + [f"async def f(a, operand_2):\n    {s.replace('S', e)}\n" for s in STATEMENTS for e in SUSPENSIONS] + [
    # assignment expressions
    *(s.replace("W", "(n := 1)") for s in (
        "W", "[W for x in y]", "[x for x in W]", "[x for x in y if W]", "[n for n in y if W]", "[[W for n in z] for x in y]", "[[1 for x in W] for x in y]", "[x for x in y if W for n in z]", "{x: W for x in y}",
        "{W: 1 for x in y for z in x}", "class C:\n    W", "class C:\n    x = [W for x in y]", "class C:\n    def f(self):\n        W", "class C(W): pass", "class C(k=W): pass", "@W\ndef f(): pass", "@W\nclass C: pass",
        "def f(x=W): pass", "def f(*, x=W): pass", "lambda x=W: 1", "lambda: W", "[lambda: W for n in y]", "[x for x in (lambda: W)()]", "x = W", "if W: pass\nelif W: pass", "while W: W", "with W as x: pass",
        "match W:\n    case 1 if W: pass", "for x in W: W", "(__debug__ := 1)", "f(a=W)", "f'{W}'", "del x[W]", "x: W = 1", "def f(x: W) -> W: pass", "[x for x, *n in y if W]", "[(m := x) for x in y for m in z]", "assert W, W")),
    # CPython's warnings
    *(f"x {o} {y}\n" for o in ("is", "is not", "==") for y in ("1", "'a'", "b''", "1.5", "1j", "()", "(1, 2)", "(1, x)", "None", "True", "...", "[]", "{}", "-1", "f''", "x")),
    *(f"{y} is x\n1 < x is {y}\n" for y in ("1", "(1, 2)", "None", "'a'", "x")),
    *(f"{y}(1)\n" for y in ("1", "'a'", "f'{x}'", "(1, 2)", "[1]", "[x for x in y]", "{}", "{1}", "{1: 2}", "{x for x in y}", "{x: 1 for x in y}", "(x for x in y)", "None", "...", "(lambda: 1)", "x")),
    *(f"{v}[{i}]\n" for v in ("1", "'a'", "b'a'", "f'{x}'", "(1, 2)", "[1]", "[x for x in y]", "{1}", "{1: 2}", "(x for x in y)", "None", "True", "...", "1.5", "(lambda: 1)", "x")
      for i in ("1", "True", "'a'", "None", "1:2", "1.5", "(1, 2)", "x", "[1]", "...")),
    "1[0] = 2\n", "del 'a'['b']\n", "for 1[0] in x: pass\n", "'a'['b'] += 1\n", "x['a'[1.5]] = 1\n", "[1][x, 'a'[None]] = 1\n", "assert (x, 'm')\n", "assert ()\n", "assert (x,), 1()\n", "(a, *b['x'[None]]) = 1\n",
    "def f(x, x): pass\n", "def f(x, *, x): pass\n", "def f(x, *x): pass\n", "def f(*x, **x): pass\n", "def f(x, /, x): pass\n", "lambda x, x: 1\n", "class C:\n    def f(self, a, self): pass\n",
    "try: pass\nexcept: pass\nexcept E: pass\n", "try: pass\nexcept E: pass\nexcept: pass\n", "def f[T: 1()](): pass\n", "class C[T: 1()]: pass\n", "@1()\ndef f(): pass\n", "def f(x: 1() = 2()) -> 3(): pass\n",
    "match x:\n    case C(y) if 1(): pass\n", "match 1():\n    case 1: pass\n", "with 1() as 2[0]: pass\n", "x: 1() = 2()\n", "x[1()]: int = 2()\n", "raise 1() from 2()\n", "return 1()\n", "(1()[0] := 2)\n",
    *(f"def f(x, y):\n    for j in y:\n        try: pass\n        finally:\n            {s.replace('K', k)}\n" for k in ("return 1()", "break", "continue", "pass") for s in (
        "K", "if x: K", "if x: pass\n            else: K", "for i in y: K", "for i in y: pass\n            else: K", "while x: K", "while x: pass\n            else: K", "with x: K", "def g(): K",
        "try: K\n            except E: pass", "try: pass\n            except E: K", "try: pass\n            finally: K", "for i in y:\n                try: K\n                finally: K",
        "match x:\n                case 1: K", "async def g():\n                try: K\n                finally: K", "class C:\n                def m(self): K")),
    # private names
    "class C:\n    __x = 1\n    __y__ = 2\n    __ = 3\n    ___ = 4\n    def __m(self, __a, *__b, __c=__d, **__e):\n        self.__x = __a.__f(__k=__v)\n        global __g\n        return lambda __p: __p\n",
    "class __C:\n    __x = 1\nclass _:\n    __x = 1\nclass ___:\n    __x = 1\n", "class A:\n    class __B(__D, metaclass=__M):\n        __x: __T = __v\n    def f(self):\n        class E:\n            __y = __z\n",
    "class C:\n    try: pass\n    except __E as __e: pass\n    match __x:\n        case __K(__y, __a=__b): pass\n        case [*__r]: pass\n        case {__m.n: 1, **__s}: pass\n        case __t: pass\n    import __mod\n    from __p import __q as __r\n",
    "class C:\n    def f(self):\n        nonlocal __n\n        del __n, self.__q\n        for __i in __j: __k += __l\n        with __o as __p: pass\n        return [__x for __x in __y if __z], f'{__w}', '__s', getattr(self, '__x')\n",
    "def f():\n    __x = 1\n    class C:\n        __y = __x\n    return __x\n", "if x:\n    class C:\n        __y = 1\n", "@__d\nclass C:\n    @__d\n    def f(self) -> __T: pass\n",
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--passes", type=Path, default=build / "tests" / "syntax_passes" / "passes.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    ap.add_argument("--stdlib", action="store_true", help="the files of this Python's library too")
    ap.add_argument("--damaged", type=int, default=2000, metavar="N", help="how many damaged programs")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "print_passes.py")
    ports = {"cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        ports["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    listed = subprocess.run(["git", "ls-files", "-z", "*.py"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.split("\0")
    paths = [ROOT / p for p in listed if p and (ROOT / p).is_file()]
    sources = [(str(p), p.read_bytes()) for p in paths]
    sources += [(f"damaged {i}", src) for i, src in enumerate(damaged(args.damaged, [s for _, s in sources]))]
    if args.stdlib:
        sources += [(str(p), p.read_bytes()) for p in sorted(Path(sysconfig.get_path("stdlib")).rglob("*.py")) if "site-packages" not in p.parts]
    sources += [(f"case {src!r}", src.encode()) for src in CASES]

    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        for i, (_, src) in enumerate(sources):
            (out / f"{i}.py").write_bytes(src)
        jobs = max(1, os.cpu_count() or 1)

        def run(cmd: list[str], what: str, lines: list[str], job: int) -> tuple[int, str]:
            """Every `jobs`-th program."""
            here = out / f"{what}.{job}.list"
            here.write_text("".join(lines[job::jobs]), encoding="utf-8")
            r = subprocess.run([*cmd, str(here)], capture_output=True, text=True, env=env)
            return (r.returncode, r.stdout + r.stderr[-3000:])

        def run_all(cmd: list[str], what: str, lines: list[str]) -> bool:
            with ThreadPoolExecutor(jobs) as pool:
                ends = list(pool.map(lambda job: run(cmd, what, lines, job), range(jobs)))
            seconds: Counter[str] = Counter()
            for code, text in ends:
                if code:
                    print(f"FAIL {what}: {text}")
                    continue
                for part in text.partition("; ")[2].split(", "):
                    name, s, _ = part.split()
                    seconds[name] += float(s)  # type: ignore[assignment]
            print(f"{what}: " + ", ".join(f"{name} {s:.2f} s" for name, s in seconds.items()))
            return not any(code for code, _ in ends)

        ok &= run_all([str(args.passes)], "ocaml", [f"{out / f'{i}.py'} {out / f'{i}.tree'} {out / f'{i}.ocaml'}\n" for i in range(len(sources))])
        parsed = [i for i in range(len(sources)) if (out / f"{i}.ocaml").exists()]
        unparsed = [name for i, (name, _) in enumerate(sources) if name.startswith("case ") and not (out / f"{i}.ocaml").exists()]
        errors: Counter[str] = Counter()
        for i in parsed:
            for line in (out / f"{i}.ocaml").read_text(encoding="utf-8", errors="replace").splitlines():
                if line.startswith("== ") and line.split()[2] == "error":
                    errors[line.split()[1]] += 1
        print(f"{len(parsed)} of {len(sources)} programs parse ({len(unparsed)} of the {len(CASES)} cases do not); errors: "
              + ", ".join(f"{n} of {name}" for name, n in errors.items()))
        for what, cmd in ports.items():
            ok &= run_all(cmd, what, [f"{out / f'{i}.tree'} {out / f'{i}.{what}'}\n" for i in parsed])
            differ = 0
            for i in parsed:
                got = out / f"{i}.{what}"
                a = (out / f"{i}.ocaml").read_bytes()
                b = got.read_bytes() if got.exists() else b"(nothing)"
                if a == b:
                    continue
                differ += 1
                if differ <= 20:
                    la, lb = a.split(b"\n"), b.split(b"\n")
                    k = next((i for i, (x, y) in enumerate(zip(la, lb)) if x != y), min(len(la), len(lb)))
                    print(f"FAIL {what}, {sources[i][0]}:\n  want {b' '.join(la[k:k + 1])[:400]!r}\n  got  {b' '.join(lb[k:k + 1])[:400]!r}")
            ok &= differ == 0
            print(f"{what}: {len(parsed) - differ} of {len(parsed)} programs the same, {differ} differ")
    print("syntax passes: the same trees" if ok else "syntax passes: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
