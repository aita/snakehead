# SPDX-License-Identifier: MIT
"""Random functions that fail in a try of their own (d[k], xs[i], s[i], a // b, raise), against CPython: compiled to C++ and on the
VM, interpreted and by its JIT, with the jumps in the place of exceptions and without (docs/design/exceptions.md, "A branch in the
place of the raise"; compiler/ocaml/src/semantic/quiet.ml).

    python tests/branch_random_test.py [--seeds A:B] [--functions N] [--cpp N] [--jobs N] [--shvm SHVM] [--keep DIR]

Most clauses cannot tell; the others print what sys.exception() and __context__ are, so an exception that is missing, or one that is
left over, shows; an exception that the function holds shows its traceback and __context__ at the end. The first N seeds of --cpp are compiled to C++ too.
"""
from __future__ import annotations

import argparse
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

HEAD = '''import sys
from collections.abc import Iterator


class Own(Exception):
    pass


class Below(Own):
    pass


def text(e: BaseException) -> str:
    return repr(e)


def shown() -> str:
    e = sys.exception()
    out = ""
    while e is not None:
        out += type(e).__name__ + text(e) + "<"
        e = e.__context__
    return out


def tell(n: int) -> int:
    print("tell", n, shown())
    return n


def deep(d: dict[int, int], k: int) -> int:
    return d[k] + 1


class Guard:
    def __enter__(self) -> None:
        pass

    def __exit__(self, kind: object, value: BaseException | None, tb: object) -> None:
        print("exit", shown())


def steps(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


'''
RAISED = {"KeyError": ["KeyError", "LookupError", "Exception"], "IndexError": ["IndexError", "LookupError", "(KeyError, IndexError)"],
          "ZeroDivisionError": ["ZeroDivisionError", "ArithmeticError", "Exception"], "ValueError": ["ValueError", "Exception"],
          "Own": ["Own", "Exception"], "Below": ["Below", "Own", "(ValueError, Own)"]}


class Maker:
    def __init__(self, r: random.Random) -> None:
        self.r = r
        self.out: list[str] = []
        self.budget = 0
        self.names = 0

    def small(self) -> str:
        return self.r.choice(["i", "a", "b", "i % 3", "a - i", "t % 5", "1", "0", "-1", "(i & 7)", "i * a"])

    def value(self) -> str:
        """An int; what may fail notes its class"""
        kind = self.r.randrange(16)
        i = self.small()
        if kind < 4:
            return f"d[{i}]"
        if kind < 7:
            return f"xs[{i}]"
        if kind == 7:
            return f"names[s[{i}]]"
        if kind == 8:
            return f"ord(s[{i}])"
        if kind == 9:
            return f"{self.small()} {self.r.choice(['//', '%'])} ({i})"
        if kind == 10:
            return f"pairs[{i}, s[0]]"
        if kind == 11:
            return f"int({self.small()} / ({i}))"
        if kind == 12:
            return f"tell({self.value()})"
        if kind == 13:
            return f"deep(d, {i})"
        if kind == 14:
            return f"({self.value()} if {i} > 1 else {self.value()})"
        return f"({self.value()} + {self.value()})"

    def clause(self, pad: str, loop: bool) -> None:
        put, r = self.out.append, self.r
        kind = r.randrange(11)
        if kind < 5:
            put(f"{pad}t -= {r.randrange(1, 9)}")
            if kind == 0:
                put(f"{pad}if t > 20:")
                put(f"{pad}    u = a")
            if kind == 1 and loop:
                put(pad + r.choice(["continue", "break"]))
            if kind == 2:
                put(f"{pad}return t")
        elif kind == 5:
            put(f"{pad}pass")
        elif kind == 6:
            put(f"{pad}got.append(u)")
            put(f"{pad}u = 3")
        elif kind == 7:
            put(f"{pad}d[u % 4] = 1")
        elif kind == 8:
            put(f"{pad}t += tell(u)")
        elif kind == 9:
            put(f"{pad}t += {self.value()}")
        else:
            put(pad + r.choice(["raise", 'raise Own("again")', 'raise ValueError("from") from None']))

    def block(self, pad: str, loop: bool, depth: int) -> None:
        for _ in range(self.r.randrange(1, 4)):
            self.statement(pad, loop, depth)

    def tried(self, pad: str, loop: bool, depth: int) -> None:
        put, r = self.out.append, self.r
        put(f"{pad}try:")
        self.block(pad + "    ", loop, depth - 1)
        seen: list[str] = []
        for c in r.sample(sorted(RAISED), r.randrange(1, 4)):
            name = r.choice(RAISED[c])
            if name in seen or "Exception" in seen:
                continue
            seen.append(name)
            named = r.random() < 0.12
            put(f"{pad}except {name}{' as e' if named else ''}:")
            if named:
                put(f'{pad}    print("named", type(e).__name__, text(e), shown())')
            self.clause(pad + "    ", loop)
        if r.random() < 0.2:
            put(f"{pad}else:")
            self.block(pad + "    ", loop, 0)
        if r.random() < 0.12:
            put(f"{pad}finally:")
            put(f'{pad}    t += tell(7)')

    def statement(self, pad: str, loop: bool, depth: int) -> None:
        put, r = self.out.append, self.r
        self.budget -= 1
        kind = r.randrange(20)
        if depth > 0 and self.budget > 0:
            if kind < 6:
                return self.tried(pad, loop, depth)
            if kind == 6:
                put(f"{pad}if {r.choice(['i % 2 == 0', 't > u', 'a < b', 'len(got) > 3'])}:")
                self.block(pad + "    ", loop, depth - 1)
                return
            if kind == 7:
                self.names += 1
                put(f"{pad}for j{self.names} in {r.choice(['range(3)', 'xs', 'steps(3)', 'list(d)'])}:")
                put(f"{pad}    u += j{self.names}")
                self.block(pad + "    ", True, depth - 1)
                return
            if kind == 8:
                put(f"{pad}with Guard():")
                self.block(pad + "    ", loop, depth - 1)
                return
        if kind < 11:
            put(f"{pad}t += {self.value()}")
        elif kind == 11:
            put(f"{pad}u = {self.value()}")
        elif kind == 12:
            put(f"{pad}d[{self.small()}] {r.choice(['+=', '-=', '*='])} {r.choice(['1', 'u', self.value()])}")
        elif kind == 13:
            put(f"{pad}xs[{self.small()}] {r.choice(['+=', '='])} {r.choice(['1', 'u', self.value()])}")
        elif kind == 14:
            put(f"{pad}got.append({self.value()})")
        elif kind == 15:
            put(f"{pad}got += [{self.value()} for k in range(2)]")
        elif kind == 16:
            put(f"{pad}if {self.value()} > 2:")
            put(f"{pad}    t += 1")
        else:
            put(f"{pad}if {self.small()} > {r.randrange(3)}:")
            put(f"{pad}    raise " + r.choice(["ValueError", 'ValueError("v")', "KeyError(i)", 'KeyError(s + "k")', "Own", "Own(u, s)", 'Below(f"{s}")', "IndexError(tell(1))",
                                                'ZeroDivisionError(str(xs[1]))', "kept", "kept"]))

    def function(self, n: int) -> None:
        put, r = self.out.append, self.r
        steps = r.random() < 0.2
        put(f"def f{n}(a: int, b: int, s: str, xs: list[int], d: dict[int, int], got: list[int]) -> {'Iterator[int]' if steps else 'int'}:")
        put("    t = 0")
        put("    u = 1")
        put("    i = b")
        put('    kept = Own("kept")')
        put('    names = {"a": 5, "é": 6}')
        put('    pairs = {(1, "a"): 7, (2, "é"): 8}')
        put(f"    for i in range({r.randrange(2, 7)}):")
        self.budget = 14
        first = len(self.out)
        self.tried("        ", True, 3)
        self.block("        ", True, 1)
        if steps:   # (a generator: its returns give nothing, and it yields)
            self.out[first:] = [line.replace("return t", "return") for line in self.out[first:]]
            put("        yield t")
        else:
            put("        t &= 0xffff")
            put("        u &= 0xff")
            put("    print(kept.__traceback__ is None, repr(kept.__context__))")
            put('    return t + u + len(names) + len(pairs)')
        put("")
        put("")
        self.steps = steps


def program(seed: int, functions: int) -> str:
    m = Maker(random.Random(seed))
    calls = []
    for n in range(functions):
        m.function(n)
        call = f"f{n}(a, b, s, xs, d, got)"
        calls.append(f"    if n == {n}:\n        return {'sum(list(' + call + '))' if m.steps else call}")
    return (HEAD + "\n".join(m.out) + "\ndef run(n: int, a: int, b: int, s: str, xs: list[int], d: dict[int, int], got: list[int]) -> int:\n" + "\n".join(calls) + '''
    return 0


def main() -> None:
    for n in range(%d):
        for a, b in [(0, 1), (2, 2), (3, 0), (-2, 5)]:
            for s in ["", "a", "éa"]:
                xs = [1, 2, 3]
                d = {0: 1, 1: 2, 2: 3, 5: 1}
                got: list[int] = []
                try:
                    print(n, run(n, a, b, s, xs, d, got) %% 1000003, len(got), xs[0] & 0xffff, len(d), shown())
                except (LookupError, ValueError, ArithmeticError, Own) as e:
                    context = e.__context__
                    print(n, type(e).__name__, text(e), "none" if context is None else type(context).__name__ + text(context), len(got))


main()
''' % functions)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", default="0:24")
    ap.add_argument("--functions", type=int, default=12)
    ap.add_argument("--cpp", type=int, default=2, help="how many of the seeds are compiled to C++ too")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    ap.add_argument("--shvm", type=Path, help="(default: built by runtime/vm/build.py)")
    ap.add_argument("--keep", type=Path)
    args = ap.parse_args()
    env = dict(os.environ, PYTHONUTF8="1", NO_COLOR="1")
    shvm = args.shvm
    if shvm is None:
        shvm = Path(subprocess.run([sys.executable, ROOT / "runtime" / "vm" / "build.py"], check=True, stdout=subprocess.PIPE, text=True).stdout.splitlines()[-1])
    first, last = map(int, args.seeds.split(":"))
    keep = args.keep or Path(tempfile.mkdtemp(prefix="branch_"))
    keep.mkdir(parents=True, exist_ok=True)

    def one(seed: int) -> str:
        path = keep / f"branch{seed}.py"
        path.write_text(program(seed, args.functions), encoding="utf-8")

        def out(command: list[str | Path], **more: str) -> str:
            p = subprocess.run(command, env={**env, **more}, capture_output=True, encoding="utf-8", errors="replace", timeout=600)
            return p.stdout + (f"exit {p.returncode}\n{p.stderr[-2000:]}" if p.returncode else "")

        want = out([sys.executable, path])
        ways = {}
        for named, options in (("", []), (", exceptions", ["-X", "no-opt=branch"])):
            image = keep / f"branch{seed}{len(options)}.shbc"
            made = out([SNAKEHEAD, "build", "--vm", path, "-o", image, *options])
            if "exit " in made:
                return f"{path}: {made}"
            ways["VM, compiled at once" + named] = out([shvm, image], SNAKEHEAD_VM_JIT="1")
            ways["VM" + named] = out([shvm, image])
            ways["VM, interpreted" + named] = out([shvm, image], SNAKEHEAD_VM_JIT="off")
        if seed - first < args.cpp:
            ways["C++"] = out([SNAKEHEAD, "run", "--native", path, "--build-dir", keep / f"build{seed}"])
        for way, got in ways.items():
            if got != want:
                a, b = want.splitlines(), got.splitlines()
                at = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                return f"{path}: {way}: line {at + 1}: {b[at:at + 3]} where CPython has {a[at:at + 3]}"
        return ""

    with ThreadPoolExecutor(args.jobs) as pool:
        wrong = [w for w in pool.map(one, range(first, last)) if w]
    for w in wrong:
        print(w)
    print(f"branch_random_test: {last - first - len(wrong)} of {last - first} programs as in CPython")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
