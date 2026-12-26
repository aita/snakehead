# SPDX-License-Identifier: MIT
"""The register VM's JIT (docs/design/jit.md) at the edges of its stencils: programs written here,
each operation with its operands in every place a stencil reads them from (a register, the value
just made, a constant), on values at the limits (small and big integers, the 48 bits of a dynamic
int, zeros, NaN, infinities, indexes in and out of range), run by a shvm with the JIT, every
function compiled at its first call, and by CPython, which must print the same.

    python tests/vm_jit_test.py [--shvm SHVM] [--snakehead EXE]

shvm is built first (runtime/vm/build.py) unless --shvm names one. (SNAKEHEAD_VM_JIT=1 makes tests/vm_test.py
run the VM's whole suite so compiled.)
"""
from __future__ import annotations

import argparse
import concurrent.futures
import os
import random
import re
import subprocess
import sys
from pathlib import Path

from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent

INTS = [0, 1, -1, 2, 3, -3, 7, 63, 64, -64, 100, 2**31 - 1, 2**31, -(2**31), 2**32, 2**32 + 1, 2**46 + 5, 2**47 - 1, 2**47,
        -(2**47), -(2**47) - 1, 2**53 + 1, 2**61, 2**62 - 1, 2**62, -(2**62), -(2**62) - 1, 2**63, -(2**63), 3**50, -(3**50)]
FLOATS = ["0.0", "-0.0", "1.5", "-2.25", "1e300", "-1e300", "1e-320", "float('inf')", "float('-inf')", "float('nan')", "4611686018427387904.0", "3.0"]
CONSTS = [0, 1, 2, 7, 8, 1024, 2**20, 2**30, 2**30 + 1, 2**31, 2**40, 2**62, 5, -1, -8]
ARITH = ["+", "-", "*", "//", "%", "&", "|", "^"]
COMPARE = ["==", "!=", "<", "<=", ">", ">="]


def program(dynamic: bool) -> str:
    """Each operation as functions f(a, b), called on every pair of values; its result or error
    printed (hashed into one line a function, so that the output stays short)."""
    out = ["# snakehead: dynamic"] if dynamic else []
    out += ["import math", "", ""]
    calls = []

    def ann(t: str) -> str:
        return "" if dynamic else f": {t}"

    def ret(t: str) -> str:
        return "" if dynamic else f" -> {t}"

    def function(name: str, params: list[tuple[str, str]], result: str, body: list[str], values: list[str]) -> None:
        out.append(f"def {name}({', '.join(p + ann(t) for p, t in params)}){ret(result)}:")
        out.extend("    " + ln for ln in body)
        out.extend(["", ""])
        loops = [f"for {p} in {v}:" for (p, _), v in zip(params, values)]
        run = [f"def run_{name}(){ret('None')}:", "    parts: list[str] = []" if not dynamic else "    parts = []"]
        depth = 1
        for ln in loops:
            run.append("    " * depth + ln)
            depth += 1
        pad = "    " * depth
        run += [pad + "try:", pad + f"    parts.append(str({name}({', '.join(p for p, _ in params)})))",
                pad + "except (ZeroDivisionError, OverflowError, IndexError, ValueError) as e:",
                pad + "    parts.append(type(e).__name__)", f"    print('{name}', ' '.join(parts))", "", ""]
        out.extend(run)
        calls.append(f"run_{name}()")

    for k, op in enumerate(ARITH):
        if dynamic and op in "&|^":
            continue
        function(f"int{k}_mm", [("a", "int"), ("b", "int")], "int", [f"return a {op} b"], ["INTS", "INTS"])
        # the left operand just made (in t), then the right, then both
        function(f"int{k}_tm", [("a", "int"), ("b", "int")], "int", [f"return (a + 0) {op} b"], ["INTS", "INTS"])
        function(f"int{k}_mt", [("a", "int"), ("b", "int")], "int", [f"return a {op} (b + 0)"], ["INTS", "INTS"])
        function(f"int{k}_tt", [("a", "int")], "int", ["b = a + 0", f"return b {op} b"], ["INTS"])
        for j, c in enumerate(CONSTS):
            if op in "//%" and c == 0:
                continue
            function(f"int{k}_k{j}", [("a", "int")], "int", [f"x = a {op} {c}", f"y = (a + 1) {op} {c}", "return x ^ y" if not dynamic else "return x * 3 + y"], ["INTS"])
    for k, op in enumerate(COMPARE):
        function(f"cmp{k}", [("a", "int"), ("b", "int")], "int",
                 [f"r = 0", f"if a {op} b:", "    r += 1", f"if (a + 0) {op} b:", "    r += 2", f"if a {op} (b + 0):", "    r += 4",
                  f"if a {op} 7:", "    r += 8", f"x = a {op} b", "if x:", "    r += 16", f"while a {op} b:", "    r += 32", "    break",
                  "return r"], ["INTS", "INTS"])
        function(f"fcmp{k}", [("a", "float"), ("b", "float")], "int",
                 [f"r = 0", f"if a {op} b:", "    r += 1", f"if (a * 1.0) {op} b:", "    r += 2", f"if a {op} (b * 1.0):", "    r += 4",
                  f"x = a {op} b", "if x:", "    r += 8", f"if a {op} 1.5:", "    r += 16", "return r"], ["FLOATS", "FLOATS"])
    for k, op in enumerate(["+", "-", "*", "/"]):
        function(f"flt{k}", [("a", "float"), ("b", "float")], "float", [f"x = a {op} b", f"y = (a * 1.0) {op} b", f"z = a {op} (b * 1.0)",
                                                                        "return x + y * z"], ["FLOATS", "FLOATS"])
        if op == "/" or dynamic:
            function(f"mix{k}", [("a", "int"), ("b", "int")], "float", [f"return a {op} b"], ["INTS", "INTS"])
    if dynamic:
        for k, op in enumerate(["+", "-", "*", "/", "<", "=="]):
            function(f"both{k}", [("a", "Any"), ("b", "Any")], "Any", [f"x = a {op} b", "return x"], ["INTS", "FLOATS"])
            function(f"both{k}r", [("a", "Any"), ("b", "Any")], "Any", [f"x = b {op} a", "return x"], ["INTS", "FLOATS"])
            function(f"both{k}k", [("a", "Any")], "Any", [f"x = a {op} 1.5", f"y = a {op} 3", "return (x, y)"], ["FLOATS"])
            function(f"both{k}i", [("a", "Any")], "Any", [f"x = a {op} 1.5", f"y = a {op} 3", "return (x, y)"], ["INTS"])
    function("unary", [("a", "int")], "int", ["r = -a", "r = r + abs(a)", "r = r + abs(a + 0) * 3", "r = r - (-(a + 0))",
                                              "if not a:", "    r += 1", "return r"], ["INTS"])
    if not dynamic:
        function("invert", [("a", "int")], "int", ["return ~a ^ ~(a + 1)"], ["INTS"])
        function("shifts", [("a", "int"), ("n", "int")], "int", ["return (a << n) ^ (a >> n) ^ ((a + 1) << 3) ^ ((a + 1) >> 3)"],
                 ["INTS", "[0, 1, 5, 40, 61, 62, 63, 64, 100]"])
        function("shift_error", [("a", "int"), ("n", "int")], "int", ["return a << n"], ["INTS", "[-1]"])
        function("funary", [("a", "float")], "float", ["return -a + abs(a) * 2.0 - (-(a * 1.0))"], ["FLOATS"])
        for k, op in enumerate(COMPARE):
            function(f"mixed{k}", [("a", "int"), ("b", "float")], "int",
                     ["r = 0", f"if a {op} b:", "    r += 1", f"if (a + 0) {op} b:", "    r += 2", f"if a {op} (b * 1.0):", "    r += 4",
                      f"if (a + 0) {op} (b * 1.0):", "    r += 8", f"if b {op} a:", "    r += 16", f"if (b * 1.0) {op} (a + 0):", "    r += 32",
                      f"x = a {op} b", f"y = b {op} (a + 0)", "if x:", "    r += 64", "if y:", "    r += 128", f"while (a > 0) {op} b:", "    r += 256", "    break",
                      "return r"], ["INTS + EXACT", "FLOATS + LARGE"])
        function("power", [("a", "float"), ("b", "float")], "float", ["x = abs(a) ** b", "return x + abs(a * 1.0) ** (b * 1.0)"], ["FLOATS", "FLOATS"])
        function("root", [("a", "float")], "float", ["return math.sqrt(a) + math.sqrt(a * 1.0)"], ["FLOATS"])
        function("trunc", [("a", "float")], "int", ["return int(a) + int(a * 1.0)"], ["FLOATS"])
        function("floats_of", [("a", "int")], "float", ["return float(a) + float(a + 1)"], ["INTS"])
    for name, elem, items in (("li", "int", "[5, 6, 7]"), ("lf", "float", "[0.5, 1.5, 2.5]"), ("lb", "bool", "[True, False, True]"),
                              ("ls", "str", "['a', 'b', 'c']")):
        store = {"int": "9", "float": "9.5", "bool": "False", "str": "'z'"}[elem]
        function(f"get_{name}", [("i", "int")], "str", [f"xs{ann(f'list[{elem}]')} = {items}", "j = i + 0", "return str(xs[i]) + str(xs[j]) + str(xs[i + 0])"],
                 ["[0, 1, 2, 3, -1, -3, -4, 2**62, -(2**62)]"])
        function(f"set_{name}", [("i", "int")], "str", [f"xs{ann(f'list[{elem}]')} = {items}", f"xs[i] = {store}", "xs[i + 0] = xs[0]", "return str(xs)"],
                 ["[0, 1, 2, 3, -1, -3, -4, 2**62, -(2**62)]"])
        function(f"app_{name}", [("n", "int")], "int", [f"xs{ann(f'list[{elem}]')} = []", "i = 0", "while i < n:", f"    xs.append({store})", "    i += 1",
                                                       "return len(xs)"], ["[0, 1, 4, 5, 40]"])
    if not dynamic:
        function("steps", [("a", "int"), ("n", "int")], "int", ["t = 0", "for i in range(a, a + n):", "    t += i % 5", "for i in range(a + n, a, -1):",
                                                                "    t += i % 7", "return t"], ["[0, -3, 2**47 - 2, 2**62 - 3]", "[0, 1, 5]"])
    out.append(f"INTS{ann('list[int]')} = [{', '.join(map(str, INTS))}]")
    if not dynamic:   # (an int and a float side by side where a float has no longer every int)
        out.append(f"EXACT: list[int] = [{', '.join(str(s * 2**53 + d) for s in (1, -1) for d in (-2, -1, 0, 1, 2))}]")
        out.append(f"LARGE: list[float] = [{', '.join(f'{s}{x}' for s in ('', '-') for x in (f'{2.0**53 - 1}', f'{2.0**53}', f'{2.0**53 + 2}', f'{2.0**62}', f'{2.0**63}'))}]")
    out.append(f"FLOATS{ann('list[float]')} = [{', '.join(FLOATS)}]")
    return "\n".join(out + calls) + "\n"


CONTROL = '''# exceptions, handlers, generators, recursion, callbacks and the collector around compiled code
from collections.abc import Generator, Iterator


class Node:
    def __init__(self, v: int, nxt: "Node | None") -> None:
        self.v = v
        self.nxt = nxt

    def total(self) -> int:
        t = 0
        n: Node | None = self
        while n is not None:
            t += n.v
            n = n.nxt
        return t


class Leaf(Node):
    def total(self) -> int:
        return -1


def deep(n: int) -> int:
    if n == 0:
        raise ValueError("bottom")
    return deep(n - 1) + 1


def endless(n: int) -> int:
    return endless(n + 1) + 1


def caught(xs: list[int], i: int) -> int:
    r = 0
    try:
        r += xs[i]
        r += 100 // xs[i]
    except IndexError:
        r = -1
    except ZeroDivisionError as e:
        print(e)
        r = -2
    finally:
        r *= 2
    return r


def squares(n: int):
    for i in range(n):
        yield i * i


def pairs(k: int) -> Iterator[int]:
    yield k
    if k % 3 == 0:
        return
    yield k + 1


def chained(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield from pairs(i)


def echo(n: int) -> Generator[int, int, str]:
    t = 0
    for i in range(n):
        t += yield t + i
    return "sum " + str(t)


def guarded(n: int) -> Iterator[int]:
    try:
        for i in range(n):
            if i == 7:
                raise ValueError("seven")
            yield i
    finally:
        print("let go", n)


def generators(n: int) -> int:
    t = 0
    for i in range(n):
        for x in pairs(i):
            t += x
        for x in guarded(4):
            if x == i % 6:
                break
            t += x
        try:
            for x in guarded(i % 10 + 1):
                t += x
        except ValueError as e:
            t += len(str(e))
        g = echo(3)
        t += next(g)
        try:
            while True:
                t += g.send(i)
        except StopIteration as e:
            t += len(repr(e))
        c = chained(i)
        t += next(c, -1)
        c.close()
        t += next(c, -1)
    return t + sum(chained(n))


def big_ints(n: int) -> int:
    a = 1
    t = 0
    for i in range(1, n):
        a = a * i + (a >> 3) - (a & i)
        if a > 1 << 200:
            a = a // (1 << 150) ^ 5
        if a % 7 == 3 or a <= t or -a >= t:
            t += a % 1000
        t += (a == t) + (a != i) + (a | 1) % 5
        try:
            t += a // (i % 11) + a % (i % 13)
        except ZeroDivisionError as e:
            t = t // 2 + len(str(e))
    return t


def texts(n: int) -> str:
    out = ""
    for i in range(n):
        s = f"{i}:{i * 0.5:.2f}" + str([i, i + 1])
        if "9" in s or s[1:3] < "5:":
            out = (out + s * 2)[-60:]
        if not s:
            print("never")
    return out


def build(n: int) -> int:
    t = 0
    for i in range(n):
        head: Node | None = None
        for j in range(20):
            head = Node(j * i, head)
        assert head is not None
        t += head.total()
    return t


def main() -> None:
    for d in (0, 1, 5, 200):
        try:
            print(deep(d))
        except ValueError as e:
            print("caught", e, d)
    try:
        print(endless(0))
    except RecursionError:
        print("too deep")
    print([caught([1, 0, 7], i) for i in range(-4, 5)])
    print(sum(squares(50)), max(squares(9)))
    print(build(300))
    nodes: list[Node] = [Node(1, None), Leaf(2, None), Node(3, Node(4, None))]
    print([n.total() for n in nodes])
    names = ["pear", "fig", "banana"]
    print(sorted(names, key=lambda s: len(s) * 10 - ord(s[0])))
    big = 1
    for i in range(1, 60):
        big = big * i
        if i % 7 == 0:
            big -= 1
    print(big)
    print(generators(60))
    print(big_ints(300))
    print(texts(80))


main()
'''


HELD = """# classes of typed code, a field of each kind that dynamic code reads in its own way
from dataclasses import dataclass
from typing import Any, NamedTuple


class Typed:
    def __init__(self, k: int) -> None:
        self.x: object = k
        self.i = k
        self.f = k + 0.5
        self.b = k % 2 == 0
        self.s = "s" + str(k)
        self.li = [k, k + 1]
        self.o: int | None = None if k % 3 == 0 else k
        self.d: dict[str, int] | int = {"a": k}
        self.u: list[tuple[int, str]] | int = [(k, "t")]
        self.g: tuple[list[int], int] | str = ([k], k)
        self.z: object = [k]

    def m(self, a: int) -> int:
        return self.i + a

    def text(self) -> str:
        return f"{self.i} {self.f} {self.b} {self.s} {self.li} {self.o} {self.d} {self.u} {self.g}"


@dataclass(frozen=True)
class Frozen:
    x: object
    i: int

    def m(self, a: int) -> int:
        return self.i * a


class Named(NamedTuple):
    x: Any
    i: int

    def m(self, a: int) -> int:
        return self.i - a
"""
LOOSE = """# snakehead: dynamic
from dataclasses import dataclass
import held


class Plain:
    x = "of the class"

    def __init__(self, k):
        self.i = k
        self.z = [k, "z"]
        if k % 2 == 0:
            self.x = k

    def m(self, a):
        return self.i + a * 2


class Other(Plain):
    def __init__(self, k):
        self.z = {k: k, "a": 1}
        self.x = [k]
        self.i = str(k)

    def m(self, a, b=3):
        return (self.i, a, b)


class Prop:
    def __init__(self, k):
        self.k = k
        self.z = (k, 2)

    @property
    def x(self):
        if self.k % 5 == 4:
            raise ValueError("no x")
        return self.k * 10

    @x.setter
    def x(self, v):
        self.k = 1 if isinstance(v, str) else 2

    def m(self, a):
        self.m2 = a
        return self.m2


@dataclass(frozen=True)
class Ice:
    x: object
    i: object

    def m(self, a):
        return a


def make(kind, k):
    if kind == 0:
        return held.Typed(k)
    if kind == 1:
        return held.Frozen(k, k)
    if kind == 2:
        return held.Named([k], k)
    if kind == 3:
        return Plain(k)
    if kind == 4:
        return Other(k)
    if kind == 5:
        return Prop(k)
    if kind == 6:
        return Ice(k, "i")
    if kind == 7:
        return [k, "b", 2.5, None]
    if kind == 8:
        return {"a": k, 0: "zero", 1: k}
    if kind == 9:
        return (k, [k])
    return "text"


def shown(o):
    return o.text() if isinstance(o, held.Typed) else repr(o) if isinstance(o, (list, dict, tuple, str)) else type(o).__name__
"""


def around_the_threshold(seed: int) -> str:
    """Dynamic code whose small functions each do one operation that has a cache or a fast path in compiled
    code, on objects of many classes: a run of one class, then another, so that a function meets each both before
    it is compiled and after, with its cache empty, filled by this class and by another."""
    rng = random.Random(seed)
    fields = ["x", "i", "f", "b", "s", "li", "o", "d", "u", "g", "z", "nosuch"]
    values = ["7", "2.5", "'v'", "None", "[1, 2]", "True", "(1, 'q')", "{'a': 3}"]
    out, bodies = [LOOSE], []

    def one(args: str, body: str) -> None:
        bodies.append((f"f{len(bodies)}", args))
        out.append(f"def {bodies[-1][0]}({args}):\n" + "".join("    " + line + "\n" for line in body.split("\n")) + "\n")

    for name in fields:
        one("o, v, k", f"return o.{name}")
        one("o, v, k", f"o.{name} = v\nreturn 0")
    one("o, v, k", "y = o.d\ny['k'] = k\nreturn y")
    one("o, v, k", "y = o.li\ny.append(k)\nreturn len(y)")
    one("o, v, k", "o.x = v\ny = o.x\no.x = k\nreturn y")
    one("o, v, k", "o.i = o.i + 1\nreturn o.i")
    one("o, v, k", "return o.m(k)")
    one("o, v, k", "return o.m(v)")
    one("o, v, k", "return o.m(k, 4)")
    for index in ("0", "1", "-1", "3", "k", "'a'", "True"):
        one("o, v, k", f"return o[{index}]")
        one("o, v, k", f"o[{index}] = v\nreturn len(o)")
    one("o, v, k", "o.append(v)\nreturn len(o)")
    one("o, v, k", "return o + o")
    one("o, v, k", "return o == v or o != o")
    one("o, v, k", "return 1 if o else 2")
    out.append("def run(f, name, kind, times, v):\n    for k in range(times):\n        o = make(kind, k)\n        try:\n            r = f(o, v, k)\n"
               "            print(name, kind, k, r if isinstance(r, (int, float, str)) else shown(r), shown(o))\n"
               "        except Exception as e:\n            print(name, kind, k, type(e).__name__, e, shown(o))\n\n\n")
    runs = [f"run({name}, {name!r}, {rng.randrange(11)}, {rng.choice([2, 5, 9, 14])}, {rng.choice(values)})\n" for name, _ in bodies for _ in range(7)]
    rng.shuffle(runs)
    return "\n".join(out) + "".join(runs)


def below_and_above(snakehead: Path, shvm: Path, out: Path, seeds: int) -> int:
    failures = 0
    (out / "held.py").write_text(HELD)

    def one(seed: int) -> str:
        src, image = out / f"around_{seed}.py", out / f"around_{seed}.shbc"
        src.write_text(around_the_threshold(seed))
        c = subprocess.run([str(snakehead), "vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            return f"does not compile: {c.stderr[-600:]}"
        got = {}
        for how in ("off", "1", "7", "20", "45"):
            r = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, timeout=300, env={**os.environ, "SNAKEHEAD_VM_JIT": how})
            # (what an uncaught error or a crash leaves; the interpreter's own answer is what counts here)
            got[how] = (r.returncode, r.stdout)
        if got["off"][0] != 0 or len(got["off"][1].splitlines()) < 1000:
            return f"interpreted: exit {got['off'][0]}, {len(got['off'][1].splitlines())} lines"
        for how, g in got.items():
            if g != got["off"]:
                a, b = got["off"][1].splitlines(), g[1].splitlines()
                k = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
                return f"compiled after {how}: exit {g[0]}, line {k + 1}: {b[k] if k < len(b) else 'none'!r}, interpreted {a[k] if k < len(a) else 'none'!r}"
        return ""

    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
        for seed, wrong in zip(range(seeds), ex.map(one, range(seeds))):
            if wrong:
                failures += 1
                print(f"FAIL around the threshold, seed {seed}: {wrong}")
    if failures == 0:
        print(f"ok   around the threshold ({seeds} programs, each compiled after 1, 7, 20 and 45 calls, against interpreted)")
    return failures


def redefined(snakehead: Path, shvm: Path) -> int:
    """A REPL that defines a function, its caller's callee and a class 60 times: the answers of an
    interpreting one, and the code of what was defined before given back."""
    text = ["def f(x):\n    return x + 1\n", "def g(n):\n    t = 0\n    for i in range(n):\n        t = t + f(i)\n    return t\n",
            "class C:\n    def m(self, x):\n        return x * 2\n",
            "def h(n):\n    c = C()\n    t = 0\n    for i in range(n):\n        t = t + c.m(i)\n    return t\n", "old = f\n"]
    for k in range(60):
        text += [f"def f(x):\n    return x + {k}\n", "g(300)", "old(5)"]
        if k % 7 == 0:
            text += [f"class C:\n    def m(self, x):\n        return x * {k}\n"]
        text += ["h(200)"]
    failures = 0
    outs = {}
    for how in ("off", "stats,1", "stats,30"):
        r = subprocess.run([str(snakehead.resolve()), "repl"], input="\n".join(text) + "\n", capture_output=True, text=True, timeout=300,
                           env={**os.environ, "SNAKEHEAD_SHVM": str(shvm.resolve()), "SNAKEHEAD_VM_JIT": how})
        outs[how] = r.stdout
        tops = [int(m) for m in re.findall(r"the cache used up to (\d+)", r.stderr)]
        # (what the first ten definitions needed is enough for the others)
        ok = r.returncode == 0 and outs[how] == outs["off"] and str(sum(i + 59 for i in range(300))) in r.stdout
        ok = ok and (how == "off" or (len(tops) >= 60 and tops[-1] <= max(tops[:12]) + 512))
        failures += not ok
        print(f"{'ok  ' if ok else 'FAIL'} functions defined anew, {how}" + (f": {tops[-1]} bytes of the cache used" if tops else ""))
    return failures


# Loops as programs have them, each a function of the number of its rounds: `leaves` runs them until they are compiled
# and looks at which instructions the compiled code was left. Without hints, the compiler writes such a loop a second time for the
# types its values have as a rule, so what a change of the compiler makes of one is seen here too.
LOOPS = '''
class Item:
    def __init__(self, n):
        self.n = n
        self.next = None
        if n % 3:
            self.extra = n

    def value(self):
        return self.n * 2


class Child(Item):
    def value(self):
        return self.n + 1


def int_and_float(n):
    out = []
    v = 0.0
    for i in range(n):
        if i < v:
            v -= 1.0
        v += 0.7
        out.append(v)
    return len(out)


def float_grid(n):
    inside = 0
    for i in range(n):
        x = i * 0.01 - 1.5
        y = -(i % 7) / 7
        k = 0
        while x * x + y * y < 4.0 and k < 3:
            x, y = x * x - y * y + 0.1, 2.0 * x * y
            k += 1
        inside += k
        inside += int(abs(y) % 2.0 // 0.5 + (x if x < 1e6 and x > 0 else 0.5) ** 0.5)
    return inside


def bytes_masked(n):
    table = bytes(range(255, -1, -1))
    data = bytearray(256)
    for i in range(n):
        at = i & 255
        data[at] = table[data[at]] ^ (i >> 3 & 15)
    return sum(data)


def a_list(n):
    xs = [0] * 16
    t = 0
    for i in range(n):
        xs[i % 16] += i
        t += xs[-1 - i % 16]
        if i in xs:
            t += 1
    return t


def rows(n):
    grid = [[0] * 8 for _ in range(8)]
    for i in range(n):
        grid[i % 8][i // 8 % 8] += 1
    return sum(sum(row) for row in grid)


def a_dict(n):
    counts = {}
    names = ["a", "bb", "ccc", "dd"]
    for i in range(n):
        key = names[i % 4]
        counts[key] = counts.get(key, 0) + 1
        if key in counts and i % 100 == 0:
            del counts[key]
    return sorted(counts.items())


def int_keys(n):
    seen = {}
    for i in range(n):
        seen[i * 7 % 1000] = i
    return len(seen), sum(v for v in seen.values()) % 1000


def a_set(n):
    s = set()
    for i in range(n):
        s.add(i % 50)
    return len(s), len({i % 9 for i in range(n)})


def objects(n):
    items = [Item(3), Child(4), Item(5)]
    t = 0
    for i in range(n):
        o = items[i % 3]
        o.next = items[(i + 1) % 3]
        t += o.value() + o.next.n
        if o.n % 3:
            t += o.extra
            o.extra = i % 5
        if o.next is None or o == items[0]:
            t += 1
        if isinstance(o, Child):
            t -= 1
    return t


def text(n):
    parts = []
    t = 0
    for i in range(n):
        s = "x" + str(i)
        if s[0] == "x" and "9" in s:
            t += len(s) + int(s[1:])
        if s < "x5":
            parts.append(f"{i}:{s}")
    return t, len(" ".join(parts))


def tuples(n):
    pairs = [(i, -i) for i in range(10)]
    t = 0
    for i in range(n):
        a, b = pairs[i % 10]
        t += a - b + pairs[i % 10][1]
        if (a, i) < (5, 0):
            t += 1
    return t


def helper(a, b=2, *, c=3):
    return a + b * c


def calls(n):
    t = 0
    for i in range(n):
        t += helper(i) + helper(i, 1) + helper(i, c=0) + max(i, 5) + min(i, 5, 7) + abs(-i)
    return t


def closures(n):
    k = 3

    def add(x):
        return x + k

    t = 0
    for i in range(n):
        t = add(t) % 1000
    return t


def countdown(n):
    while n > 0:
        yield n
        n -= 1


def generated(n):
    t = 0
    for x in countdown(n):
        t += x
    return t + sum(x for x in countdown(n) if x % 2)


def walked(n):
    xs = list(range(n))
    t = 0
    for i, x in enumerate(xs):
        t += i ^ x
    for x in reversed(xs):
        t += x
    return t, sorted(xs, key=lambda x: -x)[0]


def shifts(n):
    x = 1
    for i in range(n):
        x ^= x << 13 & 0xFFFFFFFF
        x ^= x >> 17
        x ^= x << 5 & 0xFFFFFFFF
        if not x & 1:
            x |= 2
    return x


'''
# The instructions at which a loop's compiled code may be left again and again: the collector's step and an interrupt are the
# interpreter's (RET, RET0, LOOP, FORLT, FORGT)
OFTEN = {"RET", "RET0", "LOOP", "FORLT", "FORGT"}
# Those the compiler of jit.inc has nothing for, so that compiled code is left at each: they end a function or a program, print,
# or make a function value. One more needs a stencil or a helper there, or a reason here.
NOT_COMPILED = {"PRINT", "RAISE", "RERAISE", "NEWEXC", "EXCSTR", "ECHO", "BIND", "BINDV", "HALT"}


def leaves(snakehead: Path, shvm: Path, out: Path) -> int:
    """No common loop leaves the compiled code at an instruction that it does not know."""
    failures = 0
    text = re.sub(r"/\*.*?\*/", "", (ROOT / "runtime/vm/opcodes.def").read_text(encoding="utf-8"), flags=re.S)
    source = (ROOT / "runtime/vm/jit/jit.inc").read_text(encoding="utf-8")
    source = source[source.index("void Compiler::instruction("):source.index("bool Compiler::run(")]
    known = set(re.findall(r"\b(?:case |(?:I[BCJ]|F[BCJ]|U[IF])\()(\w+)", source))
    none = {op for op in re.findall(r"OP\((\w+)\)", text) if op not in known}
    if none != NOT_COMPILED:
        failures += 1
        print(f"FAIL instructions the JIT has nothing for: {sorted(none)}, expected {sorted(NOT_COMPILED)}")
    loops = re.findall(r"^def (\w+)\(n\):", LOOPS, flags=re.M)
    loops.remove("countdown")
    rounds = 6000

    def one(loop: str) -> str:
        src, image = out / f"loop_{loop}.py", out / f"loop_{loop}.shbc"
        src.write_text(f"# snakehead: dynamic\n{LOOPS}print({loop}(20))\nprint({loop}({rounds}))\n", encoding="utf-8")
        c = subprocess.run([str(snakehead), "vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            return f"does not compile\n{c.stderr[-2000:]}"
        vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": "stats,100"}, timeout=300)
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True)
        if vm.stdout != py.stdout or vm.returncode != 0:
            return f"exit {vm.returncode} {vm.stderr[-300:]}, prints {vm.stdout!r}, CPython {py.stdout!r}"
        found = re.search(r"^jit: entered \d+ times; left at:([^;]*)", vm.stderr, flags=re.M)
        if found is None:
            return f"no figures: {vm.stderr[-300:]}"
        # (a tenth of the rounds: more than what runs before it is compiled, or a list that grows)
        many = {op: int(k) for op, k in re.findall(r"(\w+) (\d+)", found[1]) if op not in OFTEN and int(k) > rounds // 10}
        return f"compiled code was left at {many} in {rounds} rounds" if many else ""

    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
        for loop, why in zip(loops, ex.map(one, loops)):
            if why:
                failures += 1
                print(f"FAIL the loop {loop}: {why}")
    if failures == 0:
        print(f"ok   {len(loops)} loops stay in compiled code")
    return failures


# As deep as sys.setrecursionlimit() lets it: a function with many locals, whose registers may not run out before the frames do
DEEP = '''# snakehead: dynamic
import sys


def many(n):
    LOCALS
    if n == 0:
        return 0
    return SUM + many(n - 1) - SUM + 1


sys.setrecursionlimit(50000)
for _ in range(2):
    print(many(45000))
try:
    print(many(10**6))
except RecursionError:
    print("RecursionError", many(100))
'''.replace("LOCALS", "\n    ".join(f"v{i} = n + {i}" for i in range(24))).replace("SUM", " + ".join(f"v{i}" for i in range(24)))
# What a program holds that does next to nothing
IDLE = '''# snakehead: dynamic
with open("/proc/self/status") as f:
    for line in f:
        if line.startswith("RssAnon"):
            print(line.split()[1])
'''
IDLE_KB = 2500   # (0.9 MB measured; 5.6 where the room for 50,000 frames was filled in at the start)


def memory(snakehead: Path, shvm: Path, out: Path) -> int:
    """The room for deep recursions takes no memory from a program that has none."""
    if not sys.platform.startswith("linux") or b"__asan_init" in shvm.read_bytes():
        print("skip memory (Linux's /proc, and no sanitizer)")
        return 0
    src, image = out / "idle.py", out / "idle.shbc"
    src.write_text(IDLE, encoding="utf-8")
    subprocess.run([str(snakehead), "vm", str(src), "-o", str(image)], capture_output=True, check=True)
    vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True)
    held = int(vm.stdout.strip() or 10**9)
    print(f"{'ok  ' if held <= IDLE_KB else 'FAIL'} memory of a program that does nothing: {held} KB, at most {IDLE_KB}")
    return int(held > IDLE_KB)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path, help="(default: built as vm_test.py's, which has the JIT where there is a clang)")
    ap.add_argument("--seeds", type=int, default=12, help="how many programs of around_the_threshold")
    a = ap.parse_args()
    if a.shvm is None:
        built = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py")], capture_output=True, text=True)
        a.shvm = Path((built.stdout.strip().splitlines() or ["?"])[-1])
        if built.returncode != 0 or (a.shvm.parent / "shvm.nojit").exists():
            print(built.stdout + built.stderr + "FAIL: shvm does not build with the JIT")
            return 1
    require_oracle("tests/vm_jit_test.py")
    out = ROOT / "build" / "vm_jit_tests"
    out.mkdir(parents=True, exist_ok=True)
    failures = 0
    for name, text in (("typed_edges", program(False)), ("dynamic_edges", program(True)), ("control", CONTROL), ("deep", DEEP),
                       # (close() of a generator is not in dynamic code yet)
                       ("dynamic_control", "# snakehead: dynamic\n" + CONTROL.replace("        c.close()\n", ""))):
        src, image = out / f"{name}.py", out / f"{name}.shbc"
        src.write_text(text)
        c = subprocess.run([str(a.snakehead), "vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            print(f"FAIL {name}: does not compile\n{c.stderr[-3000:]}")
            failures += 1
            continue
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True)
        # compiled at once, compiled after a while (code entered in the middle), and with a
        # collection before every allocation, the objects moved
        ways = {"at once": {"SNAKEHEAD_VM_JIT": "1"}, "after 20": {"SNAKEHEAD_VM_JIT": "20"}, "interpreted": {"SNAKEHEAD_VM_JIT": "off"},
                "collecting": {"SNAKEHEAD_VM_JIT": "3", "SNAKEHEAD_GC_MINI_STRESS": "7" if "control" in name else "211", "SNAKEHEAD_GC_MINI_MOVE": "1"}}
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
            runs = list(ex.map(lambda env: subprocess.run([str(a.shvm), str(image)], capture_output=True, text=True,
                                                          env={**os.environ, **env}, timeout=300), ways.values()))
        for how, vm in zip(ways, runs):
            if vm.stdout != py.stdout or vm.returncode != py.returncode:
                failures += 1
                print(f"FAIL {name}, {how}: exit {vm.returncode}, CPython {py.returncode} {py.stderr[-300:]}{vm.stderr[-300:]}")
                for x, y in zip(py.stdout.splitlines(), vm.stdout.splitlines()):
                    if x != y:
                        k = next((i for i, (p, q) in enumerate(zip(x.split(), y.split())) if p != q), -1)
                        print(f"  {x.split()[0]}, item {k}: CPython {x.split()[k]}, the VM {y.split()[k]}")
                        break
            else:
                print(f"ok   {name}, {how} ({len(py.stdout)} bytes)")
    # where the system refuses executable memory (prctl(PR_SET_MDWE), Linux 6.3), the VM interprets
    refuse = ("import ctypes, os, sys\nif ctypes.CDLL(None).prctl(65, 1, 0, 0, 0) != 0:\n    sys.exit(77)\n"
              "os.execv(sys.argv[1], sys.argv[1:])")
    vm = subprocess.run([sys.executable, "-c", refuse, str(a.shvm), str(out / "control.shbc")], capture_output=True, text=True,
                        env={**os.environ, "SNAKEHEAD_VM_JIT": "1"}, timeout=300)
    want = subprocess.run([sys.executable, str(out / "control.py")], capture_output=True, text=True).stdout
    if vm.returncode == 77 and not vm.stdout:
        print("skip refused (this kernel has no PR_SET_MDWE)")
    elif vm.returncode != 0 or vm.stdout != want or "interpreting" not in vm.stderr:
        failures += 1
        print(f"FAIL refused: exit {vm.returncode} {vm.stderr[-300:]}")
    else:
        print("ok   refused (no executable memory: interpreted)")
    failures += redefined(a.snakehead, a.shvm)
    failures += leaves(a.snakehead, a.shvm, out)
    failures += memory(a.snakehead, a.shvm, out)
    failures += below_and_above(a.snakehead, a.shvm, out, a.seeds)
    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
