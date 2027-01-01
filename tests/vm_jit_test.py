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
import ast
import concurrent.futures
import os
import random
import re
import struct
import subprocess
import sys
from pathlib import Path

import image_listing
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
    out = ["# snakehead: mode=python"] if dynamic else []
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


# Constant divisors, which the JIT turns into multiplications: around the multiples of each, up to and past the widths its code
# tells apart
DIVISORS = [1, 2, 3, 5, 6, 7, 9, 10, 11, 12, 13, 25, 60, 64, 100, 101, 127, 641, 1000, 1023, 1024, 1025, 3600, 65535, 65537, 86400, 1000003, 16777213, 2**29 + 11,
            2**30 - 1, 2**30, 2**30 + 1, 2**31 - 19, 2**31 - 1, 2**31, 2**31 + 1, 2**32 - 5, 2**32 + 15, 2**46 - 1]


def divisions(dynamic: bool) -> str:
    head = "# snakehead: mode=python\n" if dynamic else ""
    a, b, c = ("", "", "") if dynamic else (": int", ": list[int]", " -> int")
    out = [head + f"def near(d{a}){'' if dynamic else ' -> list[int]'}:\n    xs{b} = [0, 1, -1, d, -d]\n"
           f"    for top in (2**30, 2**31, 2**32, 2**33, 2**46, 2**47, 2**48, 2**61, 2**62, 2**63, d * 1000):\n        k = top // d * d\n"
           "        xs.extend([k - d - 1, k - d, k - 1, k, k + 1, k + d - 1, k + d, top - 1, top, -k, -k - 1, -k + 1])\n    return xs\n"]
    for i, d in enumerate(DIVISORS):
        out.append(f"def by{i}(x{a}){c}:\n    return (x % {d}) * 3 + x // {d} + ((x + 1) % {d}) * 5 + (x + 1) // {d}\n\n\n"
                   f"def run{i}(){'' if dynamic else ' -> None'}:\n    t = 0\n    for x in near({d}):\n        r = by{i}(x)\n        t = (t * 31 + r) % 1000000007\n    print({d}, t)\n")
    return "\n\n".join(out + [f"run{i}()" for i in range(len(DIVISORS))]) + "\n"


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
LOOSE = """# snakehead: mode=python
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
        c = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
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


# One instruction for objects of one class, of two, of four and of seven, in turn: a cell holds four
CLASSES = """# snakehead: mode=python
class Base:
    def __init__(self, k):
        self.k = k
        self.last = None
        if k % 2 == 0:
            self.maybe = k

    def m(self, a):
        return self.k + a


class A(Base):
    def __init__(self, k):
        self.other = 1
        self.late = k
        Base.__init__(self, k)

    def m(self, a):
        return self.k - a


class B(A):
    def m(self, a):
        return (self.k, a)


class C(Base):
    def __init__(self, k):
        self.p = self.q = 0
        self.k = str(k)
        self.last = k

    def m(self, a):
        return self.k * 2

    def later(self):
        return self.maybe


class D(C):
    maybe = "of the class"


class E:
    def __init__(self, k):
        self.last = k

    @property
    def k(self):
        return "k of E"

    def m(self, a):
        return self.last


class F(Base):
    def m(self, a, b=5):
        return a * b


def get(o):
    return o.k


def put(o, v):
    o.last = v
    return o.last


def call(o, v):
    return o.m(v)


def unset(o):
    try:
        return o.maybe
    except AttributeError as e:
        return str(e)


def bump(o):
    o.maybe = 7


# fields of every kind read by code that knows no class, some of a class that records its writes
class Kinds:
    def __init__(self, k):
        self.i = k * 2**59
        self.f = k * 0.5
        self.b = k % 2 == 1
        self.s = "s" * k
        self.o = None if k == 0 else Base(k)
        self.l = [k]
        self.a = k if k % 2 else "a"


class Few(Kinds):
    def __init__(self, k):
        Kinds.__init__(self, k)
        self.i = k - 2**47
        if k == 1:
            self.seen = 1.5


class Slot:
    i = f = b = s = o = l = a = "of the class"

    def __init__(self, k):
        if k:
            self.i = k
            self.f = None


class Alike:
    def __init__(self, k):
        self.k = k

    def __eq__(self, o):
        return isinstance(o, Alike) and self.k == o.k


class Vector:
    def __init__(self):
        self.items = []

    def append(self, v):
        self.items.append(v)

    def add(self, v):
        self.items.append(v)
        return self


def kinds(o):
    n = 0 if o.o is None else 1
    return (o.i, o.f, o.b, o.s, n, o.a, len(o.l))


def same(a, b):
    return (a == b, a != b, a is b, a is not b, type(a) is type(b))


def adds(o, v):
    o.append(v)
    return len(o.items if isinstance(o, Vector) else o)


def add_to(o, v):
    o.add(v)
    return len(o.items if isinstance(o, Vector) else o)


def apply(f, v):
    return f(v)


def values(n):
    out = {}
    many = [k(i) for i in range(3) for k in (Kinds, Few, Slot)]
    mixed = [Base(1), A(1), None, B(2), C(1), Alike(1), Alike(1), Alike(2), 1, 1.0, "s", (), True, D(3), E(4)]
    lists = [Vector(), [], Vector()]
    sets = [Vector(), set()]

    def make(k):
        j = k * 2
        return lambda v: v + k * j

    def own(v):
        return v + n

    fs = [make(1), abs, make(3), Base(4).m, own, B(5).m, lambda v: -v, make(2), F(3).m, str, lambda v: [v, n], lambda v: None]
    for i in range(n):
        o = many[i % len(many)]
        r = [kinds(o)]
        if i % 40 == 39:
            many[i % len(many)].i = i
        a, b = mixed[i % len(mixed)], mixed[(i // 7) % len(mixed)]
        r.append(same(a, b))
        adds(lists[i % 3], i)
        add_to(sets[i % 2], i % 5)
        r.append(apply(fs[(i // 3) % len(fs)], i % 4))
        out[str(r)] = out.get(str(r), 0) + 1
    return sorted(out.items()), [adds(o, 0) for o in lists], [add_to(o, 0) for o in sets]


def rounds(classes, n):
    objects = [c(i) for i in range(3) for c in classes]
    seen = {}
    for i in range(n):
        o = objects[i % len(objects)]
        r = (get(o), put(o, i % 5), call(o, 3), unset(o))
        if i % 50 == 49:
            bump(o)
        key = f"{type(o).__name__} {r}"
        seen[key] = seen.get(key, 0) + 1
    return sorted(seen.items())


"""


# Slices of lists: the bounds of the short way and those of the general one
SLICES = """# snakehead: mode=python
class Two:
    def __index__(self):
        return 2


def get(xs, a, b, s):
    return xs[a:b:s]


def put(xs, a, b, s, ys):
    xs[a:b:s] = ys
    return xs


def head(xs, b):
    return xs[:b]


def flip(xs, k):
    xs[:k + 1] = xs[k::-1]
    return xs


def main():
    n = 0
    bounds = [None, 0, 1, 3, -1, -2, -9, 9, 2**47, -(2**62), 2**80, True, Two(), 1.5, "a"]
    steps = [None, 1, 2, -1, -3, 0, 2**70, -(2**70), "s"]
    kinds = [[0, 1, 2, 3, 4], [], ["a", None, 2.5, [1]], (1, 2, 3), "text", b"bytes", bytearray(b"array")]
    values = [[7, 8], [], [1, 2, 3, 4, 5], (9,), "xy", 3, None]
    for xs in kinds:
        out = []
        for a in bounds:
            for b in bounds:
                for s in steps:
                    try:
                        out.append(str(get(xs, a, b, s)))
                    except (TypeError, ValueError) as e:
                        out.append(str(e))
        print(out)
    for ys in values:
        out = []
        for a in bounds:
            for b in bounds:
                for s in steps:
                    xs = [0, 1, 2, 3, 4]
                    try:
                        put(xs, a, b, s, ys)
                    except (TypeError, ValueError) as e:
                        n += 1
                        out.append(type(e).__name__)
                    out.append(str(xs))
        print(out)
    xs = [1, 2, 3, 4]
    print(put(xs, 1, 2, None, xs), put(xs, None, None, None, xs), put(xs, None, None, -1, xs), n)
    ys = head(xs, 3)
    ys[0] = "own"
    print(xs, ys, [flip([i, 1, 2, i], i) for i in range(6)])
    big = [[i] for i in range(300)]
    for i in range(300):
        big[i % 7:] = big[: -(i % 7) or None] + [[i]] * (i % 3)
        flip(big, i % 50)
    print(len(big), sum(x[0] for x in big))


main()
"""


# Calls whose arguments are converted, where there is no room for one more frame
CONVERTING = """# snakehead: mode=python
import sys


class N:
    def __init__(self, f=None):
        self.d = 0
        self.f = f

    def down(self, o, n: int, x: float, s: str, b: bool):
        o.d = o.d + 1
        if n == 0:
            return (o.d, x, s, b)
        return o.down(o, n - 1, x, s, not b)


def walk(g, o, n: int, x: float):
    o.d = o.d + 1
    if n == 0:
        return o.d
    return g(g, o, n - 1, x)


def by_field(o, n: int, b: bool):
    return b if n == 0 else o.f(o, n - 1, not b)


def deepest(f):
    try:
        return f()
    except RecursionError:
        return "RecursionError"


def main():
    for limit in (1000, 300, 3000):
        sys.setrecursionlimit(limit)
        for n in (3, 10, 250, 500, 900, 2500, 10**6):
            print(limit, n, deepest(lambda: walk(walk, N(), n, 1.0)), deepest(lambda: N().down(N(), n, 1.0, "s", n > 5)), deepest(lambda: by_field(N(by_field), n, True)))


main()
"""


def narrow_lists() -> str:
    """Lists of each fixed width, read, changed and grown by typed code: items at their type's ends, an index from the end or out of range,
    a list that a field and another function hold, a tuple[T, ...], a comprehension."""
    out = ["from snakehead import f32, i8, i16, i32, u8, u16, u32", "", ""]
    kinds = {"i8": (-(2**7), 2**7 - 1), "u8": (0, 2**8 - 1), "i16": (-(2**15), 2**15 - 1), "u16": (0, 2**16 - 1), "i32": (-(2**31), 2**31 - 1), "u32": (0, 2**32 - 1), "f32": (0, 0)}
    for t, (low, high) in kinds.items():
        plain = "float" if t == "f32" else "int"
        items = "0.1, -0.0, 1e30, -2.5, float('inf'), float('nan'), 7.0" if t == "f32" else f"{low}, {high}, 0, 1, {high // 3}, {low // 2}, 7"
        out += [f"class Held_{t}:", f"    def __init__(self, xs: list[{t}]) -> None:", "        self.xs = xs", "", "",
                f"def get_{t}(xs: list[{t}], i: int) -> {plain}:", f"    return {plain}(xs[i])", "", "",
                f"def put_{t}(xs: list[{t}], i: int, v: {plain}) -> None:", f"    xs[i] = {t}(v)", "", "",
                f"def total_{t}(o: Held_{t}, n: int) -> {plain}:", f"    t: {plain} = 0", "    for i in range(n):", f"        t += {plain}(o.xs[i % len(o.xs)])",
                f"        o.xs[i % len(o.xs)] = {t}(t if t < 1000 else 3)", "    for x in o.xs:", f"        t += {plain}(x)", "    return t", "", "",
                f"def of_tuple_{t}(xs: tuple[{t}, ...]) -> list[{plain}]:", f"    return [{plain}(x) for x in xs]", "", "",
                f"def all_{t}() -> None:", f"    xs = [{t}(v) for v in [{items}]]",
                "    for i in [*range(-9, 9), 2**40, 2**62, 2**70, -(2**70)]:", "        try:", f"            print(i, get_{t}(xs, i))", f"            put_{t}(xs, i, get_{t}(xs, -i))",
                "        except IndexError as e:", "            print(i, e)", f"        print([{plain}(x) for x in xs])",
                f"    grown: list[{t}] = []", "    for i in range(300):", f"        grown.append({t}(i * {'0.3' if t == 'f32' else '1000003 - 5000'}))",
                f"        grown[-1] = {t}({plain}(grown[-1]) + {plain}(grown[i // 2]))", f"    print(len(grown), [{plain}(x) for x in grown])",
                f"    print(total_{t}(Held_{t}([{t}(1), {t}(2), {t}(3)]), 200), total_{t}(Held_{t}(grown), 1000), of_tuple_{t}(tuple(grown[:5])))",
                f"    kept = grown", "    kept.append(kept[3])", f"    grown.append({t}(9))", f"    print(len(kept), {plain}(kept[-1]), {plain}(kept[-2]), get_{t}(grown, 300), total_{t}(Held_{t}(grown), 50))", "", ""]
    return "\n".join([*out, "def main() -> None:", *(f"    all_{t}()" for t in kinds), "", "", "main()", ""])


def other_kinds(shvm: Path, image: Path, want: str) -> int:
    """The kind that an instruction names for a list of fixed-width items is a hint: with others in the image the program does the same."""
    failures = 0
    data = image.read_bytes()
    for shift in (1, 3, 0x7FFFFFF0):
        changed, n = bytearray(data), 0
        for f in image_listing.read_image(data).funcs:
            pc = 0
            while pc < len(f.code):
                op = image_listing.OPS[f.code[pc] & 255]
                if op in ("LGETV", "LSETV", "LAPPENDV"):
                    struct.pack_into("<I", changed, f.code_at + 4 * (pc + 1), 5 + (f.code[pc + 1] - 5 + shift) % 7 if shift < 7 else shift)
                    n += 1
                pc += 1 + (2 if op in image_listing.TWO_WORDS else 1 if op in image_listing.ONE_WORD else 0)
        other = image.with_suffix(".other.shbc")
        other.write_bytes(changed)
        vm = subprocess.run([str(shvm), str(other)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": "1"}, timeout=300)
        good = n > 50 and vm.returncode == 0 and vm.stdout == want
        failures += not good
        print(f"{'ok  ' if good else 'FAIL'} other kinds named for lists of fixed-width items ({n} instructions, by {shift}){'' if good else vm.stderr[-300:]}")
    return failures


def without_hints(text: str) -> str:
    """The same program as dynamic code."""
    tree = ast.parse(text)
    for n in ast.walk(tree):
        if isinstance(n, ast.FunctionDef):
            n.returns = None
        elif isinstance(n, ast.arg):
            n.annotation = None
        for field, body in list(ast.iter_fields(n)):
            if isinstance(body, list):
                setattr(n, field, [ast.copy_location(ast.Assign([x.target], x.value), x) if isinstance(x, ast.AnnAssign) and x.value else x for x in body])
    return "# snakehead: mode=python\n" + ast.unparse(tree) + "\n"


# An Any read as what a test said it is, or the code around it: classes and their subclasses, typed lists and dicts, functions, strs
READ_AS = """from collections.abc import Callable


class Shape:
    def __init__(self, k: int) -> None:
        self.k = k
        self.ints: list[int] | None = None
        self.either: list[str] | int | None = None
        self.table: dict[str, int] | None = None
        self.word: str | int | None = None

    def area(self) -> int:
        return self.k


class Square(Shape):
    def area(self) -> int:
        return self.k * self.k


class Cube(Square):
    pass


class Other:
    def __init__(self, k: int) -> None:
        self.k = k


def read(o: Shape, i: int) -> int:
    t = 0
    if o.ints is not None:
        o.ints[i % 3] += 1
        t += o.ints[i % 3] + len(o.ints)
    e = o.either
    if isinstance(e, list):
        t += len(e[i % len(e)])
    elif isinstance(e, int):
        t -= e
    if o.table is not None:
        o.table["a"] = i
        t += o.table["a"] + len(o.table)
    if o.word == "yes" or o.word == 7:
        t += 1000
    return t


def kind(x: object) -> str:
    if isinstance(x, Square):
        return f"square {x.area()}"
    if isinstance(x, Shape):
        return f"shape {x.area()}"
    if isinstance(x, list):
        return f"list {len(x)}"
    if isinstance(x, dict):
        return f"dict {len(x)}"
    if isinstance(x, str):
        return "str " + x
    return "none of them"


def same(a: str | None, b: str | None) -> int:
    return (a == b) + 2 * (a != b)


def main() -> None:
    shapes = [Shape(3), Square(4), Cube(5), Shape(6)]
    shapes[0].ints = [1, 2, 3]
    shapes[1].either = ["a", "bcd"]
    shapes[1].word = "yes"
    shapes[2].table = {"a": 1, "b": 2}
    shapes[2].either = 5
    shapes[3].ints = [7, 8, 9]
    shapes[3].word = 7
    values: list[object] = [*shapes, Other(1), [1], ["a"], [2.5], {"a": 1}, {"b": 2, "c": 3}, "text", 5, 2.5, None, True, (1, 2)]
    total = 0
    seen: dict[str, int] = {}
    for i in range(400):
        total += read(shapes[i % 4], i)
        k = kind(values[(i * 7) % len(values)])
        seen[k] = seen.get(k, 0) + 1
    print(total, sorted(seen.items()))
    words: list[str | None] = [None, "", "a", "b", "\\0", "a\\0", "\u00e9", "\u00e8", "e\u00e9"]
    for n in (6, 7, 8, 9, 15, 16, 17, 40):
        words += ["x" * n, "x" * (n - 1) + "y", "y" + "x" * (n - 1)]
    copies = [None if w is None else "".join(list(w)) for w in words]
    print([sum(same(a, b) * (i + j) for j, b in enumerate(copies)) for i, a in enumerate(words)])


main()
"""


def classes(snakehead: Path, shvm: Path, out: Path) -> int:
    """An instruction that meets several classes answers as CPython; one that meets four asks the VM for each class
    a few times, not at each round."""
    failures = 0
    runs = "ALL = [Base, A, B, C, D, E, F]\nfor k in (1, 2, 4, 7, 3, 7):\n    for at in range(0, 7, 2):\n        print(rounds((ALL + ALL)[at:at + k], 300))\n"
    # (a method hidden by an object's own attribute, once compiled code calls it)
    hidden = "x = A(4)\nx.m = lambda a: 'its own'\nprint([call(o, 1) for o in (Base(1), x, A(4), B(2), C(1), x)])\nprint(rounds(ALL[:4], 100))\n"
    kinds = "for n in (3, 30, 700):\n    print(values(n))\n"
    # (B's m with a str: a parameter that is seen with ints alone has their type, and its argument is converted at the call:
    # classes_converted)
    kept = "for c in (Base, A, B, C):\n    print(get(c(2)))\nprint(call(B(2), 's'))\nprint(len(rounds([Base, A, B, C], ROUNDS)))\n"
    # (every attribute set from the start, none of the class: what a cell can hold)
    steady = CLASSES.replace("if k % 2 == 0:\n            self.maybe", "self.maybe").replace("self.last = k\n", "self.last = self.maybe = k\n").replace('maybe = "of the class"', "pass")
    for name, text, modes in (("classes", CLASSES + runs + hidden + kinds, ("1", "2", "50", "off")),
                              ("classes_kept", steady + kept.replace("ROUNDS", "40000"), ("stats,100",)),
                              ("classes_converted", steady + kept.replace("ROUNDS", "40000").replace("print(call(B(2), 's'))\n", ""), ("stats,100",))):
        src, image = out / f"{name}.py", out / f"{name}.shbc"
        src.write_text(text, encoding="utf-8")
        c = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            print(f"FAIL {name}: does not compile\n{c.stderr[-2000:]}")
            failures += 1
            continue
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True)
        for mode in modes:
            vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": mode}, timeout=300)
            why = "" if vm.stdout == py.stdout and vm.returncode == py.returncode else f"exit {vm.returncode}, CPython {py.returncode} {py.stderr[-300:]}{vm.stderr[-300:]}"
            if not why and mode.startswith("stats"):
                asked = re.search(r"the cells asked for (\d+)", vm.stderr)
                if asked is None or int(asked[1]) > 1000:
                    why = f"the cells asked for {asked and asked[1]} times in 40000 rounds"
            if why:
                failures += 1
                print(f"FAIL {name}, {mode}: {why}")
                for x, y in zip(py.stdout.splitlines(), vm.stdout.splitlines()):
                    if x != y:
                        print(f"  CPython {x[:300]}\n  the VM  {y[:300]}")
                        break
    if failures == 0:
        print("ok   several classes at one instruction")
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
    # (a function that a value and compiled code still call when its name has another: its code is gone, its arguments are converted)
    text += ["def typed(n: int, b: bool, x: float):\n    return (n, b, x)\n", "def use(fn, n):\n    r = None\n    for i in range(n):\n        r = fn(i, i % 2 == 0, 0.5)\n    return r\n",
             "kept = typed", "use(kept, 300)", "def typed(n: int, b: bool, x: float):\n    return n\n", "use(kept, 4)", "use(typed, 300)", "use(kept, 301)"]
    failures = 0
    outs = {}
    most = 0   # of the cache, the way before
    for how in ("off", "stats,1", "stats,30"):
        r = subprocess.run([str(snakehead.resolve()), "repl"], input="\n".join(text) + "\n", capture_output=True, text=True, timeout=300,
                           env={**os.environ, "SNAKEHEAD_SHVM": str(shvm.resolve()), "SNAKEHEAD_VM_JIT": how})
        outs[how] = r.stdout
        tops = [int(m) for m in re.findall(r"the cache used up to (\d+)", r.stderr)]
        # (what the first ten definitions needed is enough for the others. After 30 rounds of a loop, rather than one, some code is
        #  first compiled at a later definition: then nothing is added in the second half, and no more is used than from one round on)
        ok = r.returncode == 0 and outs[how] == outs["off"] and str(sum(i + 59 for i in range(300))) in r.stdout
        ok = ok and (how == "off" or (len(tops) >= 60 and (tops[-1] <= max(tops[:12]) + 512 or (how == "stats,30" and tops[-1] == tops[len(tops) // 2 + 2] <= most + 512))))
        most = max(tops, default=0)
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
# The same of code with hints, which has instructions of its own for lists, dicts, strs, tuples and calls by their types
TYPED_LOOPS = '''
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from typing import Protocol


@dataclass
class Vec:
    x: float
    y: float

    def dot(self, o: "Vec") -> float:
        return self.x * o.x + self.y * o.y


class Shape:
    def __init__(self, k: int) -> None:
        self.k = k
        self.next: Shape | None = None
        self.extra = k

    def area(self) -> int:
        return self.k


class Square(Shape):
    def area(self) -> int:
        return self.k * self.k


class Sized(Protocol):
    def area(self) -> int: ...


def measured(s: Sized) -> int:
    return s.area()


def ints(n: int) -> int:
    t = 1
    for i in range(1, n):
        t = (t * 31 + i // 3 - i % 7) & 0xFFFFF
        t ^= (i << 3) | (t >> 2)
        t += abs(-i) + max(i, 5) - min(i, t) + ~i + (2 ** (i % 5))
        if t == i or t >= 1 << 40:
            t -= 1
    return t


def floats(n: int) -> str:
    x = 0.5
    k = 0
    for i in range(n):
        x = x * 1.01 + i / 3 - float(i) * 0.25 + abs(-x) ** 0.5
        x = x % 100.0 + x // 50.0
        if x > i or i == x:
            k += int(x)
    return f"{x:.6f} {k}"


def lists(n: int) -> int:
    xs = [0] * 16
    fs = [0.5] * 16
    bs = [False] * 16
    ss = ["a", "b", "c"]
    vs = [Vec(1.0, 2.0), Vec(0.5, 0.25)]
    t = 0
    for i in range(n):
        xs[i % 16] += i
        fs[i % 16] += 0.5
        bs[i % 16] = not bs[i % 16]
        ss[i % 3] = ss[(i + 1) % 3]
        vs[i % 2] = vs[(i + 1) % 2]
        if bs[i % 16] and ss[i % 3] == "b" and i in xs:
            t += len(xs) + xs.index(xs[3]) + xs.count(1)
        t += xs[-1 - i % 16] + int(fs[i % 16]) + int(vs[i % 2].x)
    return t


def grown(n: int) -> int:
    xs: list[int] = []
    fs: list[float] = []
    bs: list[bool] = []
    ss: list[str] = []
    for i in range(n):
        xs.append(i)
        fs.append(i * 0.5)
        bs.append(i % 3 == 0)
        ss.append("s")
    return sum(xs) + len(fs) + len(bs) + len(ss)


def sliced(n: int) -> int:
    xs = list(range(20))
    s = "abcdefghij"
    t = 0
    for i in range(n):
        t += len(xs[i % 5 : 10]) + xs[2:9][3] + len(s[i % 4 : 8])
        xs[0], xs[1] = xs[1], xs[0]
    return t


def dicts(n: int) -> int:
    d: dict[str, int] = {}
    e: dict[int, float] = {}
    names = ["a", "bb", "ccc", "dd"]
    t = 0
    for i in range(n):
        d[names[i % 4]] = d.get(names[i % 4], 0) + 1
        e[i % 50] = i * 0.5
        if names[i % 3] in d and i % 50 in e:
            t += d[names[i % 3]] + len(d) + int(e[i % 50])
        if i % 9 == 0:
            del d[names[i % 4]]
        for k in d:
            t += len(k)
        for _, v in d.items():
            t += v
    return t


def strs(n: int) -> int:
    t = 0
    words = ["x", "yy", "x9"]
    for i in range(n):
        s = words[i % 3] + str(i)
        if s[0] == "x" and "9" in s and s != "x9":
            t += len(s) + int(s[1:]) + ord(s[1])
        if s < words[1] or repr(s) >= "z":
            t += len(f"{i}:{s}" * 2) + int("15")
    return t


def tuples(n: int) -> int:
    pairs = [(i, str(i)) for i in range(10)]
    t = 0
    for i in range(n):
        a, b = pairs[i % 10]
        t += a + len(b)
        if (a, b) < (5, "z") or (a, b) == pairs[2]:
            t += 1
    return t


def objects(n: int) -> int:
    items = [Shape(1), Square(2), Shape(3)]
    t = 0
    for i in range(n):
        o = items[i % 3]
        o.next = items[(i + 1) % 3]
        t += o.area() + measured(o)
        if o.next is not None:
            t += o.next.k
        if o.k % 2:
            t += o.extra
            o.extra = i % 5
        if isinstance(o, Square) or o is items[0]:
            t -= 1
    return t


def values(n: int) -> float:
    v = Vec(1.0, 2.0)
    for i in range(n):
        v = Vec(v.y, i % 3)
        v.x += v.dot(Vec(0.5, 0.5))
        if v == Vec(1.0, 2.0):
            v.y -= 1
    return v.x + v.y


def called(n: int) -> int:
    k = 3
    fs: list[Callable[[int], int]] = [lambda x: -x, lambda x: x + k]
    t = 0
    for i in range(n):
        t += fs[1](i) - fs[1](k)
    return t


def countdown(n: int) -> Iterator[int]:
    while n > 0:
        yield n
        n -= 1


def generated(n: int) -> int:
    t = 0
    for x in countdown(n):
        t += x
    for i in range(n, 0, -1):
        t -= i
    return t + sum(x for x in countdown(n) if x % 2)


def optional(n: int) -> int:
    t = 0
    last: int | None = None
    either: int | str = 0
    anything: object = 1
    for i in range(n):
        if last is not None and last != i:
            t += last
        last = None if i % 3 == 0 else i
        either = str(i) if i % 2 else i
        if isinstance(either, int):
            t += either
        anything = i * 0.5 if i % 5 else i
        if isinstance(anything, float):
            t += int(anything)
    return t


'''
# ... over lists of fixed-width items (apart: loading_test.py compiles TYPED_LOOPS as a loaded module)
NARROW_LOOPS = '''
from snakehead import f32, i32, u8


def narrow(n: int) -> float:
    a = [u8(i % 256) for i in range(n + 2)]
    b = [i32(i) for i in range(n)]
    c = [f32(i) for i in range(n)]
    t = 0.0
    for i in range(n):
        b[i] = i32(int(a[i]) + int(a[i + 1]))
        a[i] = u8(int(b[i]) // 2)
        t += float(c[i]) * 0.5 + int(b[i])
        c[i] = f32(t)
    return t


'''
# The instructions at which a loop's compiled code may be left again and again: the collector's step and an interrupt are the
# interpreter's (RET, RET0, LOOP, FORLT, FORGT)
OFTEN = {"RET", "RET0", "LOOP", "FORLT", "FORGT"}
# Those the compiler of jit.inc has nothing for, so that compiled code is left at each: they end a function or a program, print,
# or make a function value. One more needs a stencil or a helper there, or a reason here.
NOT_COMPILED = {"PRINT", "RAISE", "RERAISE", "NEWEXC", "EXCSTR", "ECHO", "BIND", "BINDV", "HALT"}


def common_loops() -> list[tuple[str, str]]:
    """The functions of LOOPS and TYPED_LOOPS to call with a number of rounds, each with its text."""
    return [(text, loop) for text in (LOOPS, TYPED_LOOPS) for loop in re.findall(r"^def (\w+)\(n(?:: int)?\)", text, flags=re.M) if loop != "countdown"]


def left(figures: str, rounds: int) -> str:
    """What is wrong with the figures (SNAKEHEAD_VM_JIT=stats) of a program that ran a loop: "" where it stayed in compiled code."""
    found = re.search(r"^jit: entered \d+ times; left at:([^;]*)", figures, flags=re.M)
    if found is None:
        return f"no figures: {figures[-300:]}"
    # (a tenth of the rounds: more than what runs before it is compiled, or a list that grows)
    many = {op: int(k) for op, k in re.findall(r"(\w+) (\d+)", found[1]) if op not in OFTEN and int(k) > rounds // 10}
    # (MIR's code of a loop within another ends with that loop, each time: only today's JIT is asked here)
    return f"compiled code was left at {many} in {rounds} rounds" if many and "SNAKEHEAD_VM_MIR" not in os.environ else ""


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
    loops = [*common_loops(), (NARROW_LOOPS, "narrow")]
    rounds = 6000

    def one(which: tuple[str, str]) -> str:
        text, loop = which
        name = f"loop_{loop}" if text is LOOPS else f"typed_loop_{loop}"
        src, image = out / f"{name}.py", out / f"{name}.shbc"
        src.write_text(f"{'# snakehead: mode=python' if text is LOOPS else ''}\n{text}print({loop}(20))\nprint({loop}({rounds}))\n", encoding="utf-8")
        c = subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            return f"does not compile\n{c.stderr[-2000:]}"
        vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True, env={**os.environ, "SNAKEHEAD_VM_JIT": "stats,100"}, timeout=300)
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, env={**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")})
        if vm.stdout != py.stdout or vm.returncode != 0:
            return f"exit {vm.returncode} {vm.stderr[-300:]}, prints {vm.stdout!r}, CPython {py.stdout!r}"
        return left(vm.stderr, rounds)

    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as ex:
        for loop, why in zip(loops, ex.map(one, loops)):
            if why:
                failures += 1
                print(f"FAIL the loop {loop[1]}{'' if loop[0] is LOOPS else ' (typed)'}: {why}")
    if failures == 0:
        print(f"ok   {len(loops)} loops stay in compiled code")
    return failures


# As deep as sys.setrecursionlimit() lets it: a function with many locals, whose registers may not run out before the frames do
DEEP = '''# snakehead: mode=python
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
# How deep each kind of call goes under a limit above 1000 and below (tests/vm/cases/dynamic_recursion_limit.py, which programs compiled to
# C++ run too, whose stack may hold less, has the same without the depths)
LIMITS = '''# snakehead: mode=python
import sys


def down(n):
    return 0 if n == 0 else 1 + down(n - 1)


def by_key(n):
    return n if n == 0 else sorted([n], key=lambda v: by_key(n - 1))[0]


def counted(n):
    if n:
        yield n
        yield from counted(n - 1)


class Nested:
    def __init__(self, inner):
        self.inner = inner

    def __eq__(self, other):
        return self.inner == other.inner


def nest(n):
    o = Nested(0)
    for _ in range(n):
        o = Nested(o)
    return o


def attempt(f, n):
    try:
        return f(n)
    except RecursionError:
        return "RecursionError"


def main():
    print(attempt(down, 900), attempt(down, 2500))
    sys.setrecursionlimit(3000)
    for _ in range(3):
        print(attempt(down, 2500), attempt(down, 4000), attempt(by_key, 100), attempt(lambda n: sum(counted(n)), 300))
        print(attempt(lambda n: nest(n) == nest(n), 700))
    try:
        sys.setrecursionlimit(1)
    except RecursionError as e:
        print(type(e).__name__)
    sys.setrecursionlimit(500)
    print(attempt(down, 400), attempt(down, 600), sys.getrecursionlimit())


main()
'''
IDLE = '''# snakehead: mode=python
with open("/proc/self/status") as f:
    for line in f:
        if line.startswith("RssAnon"):
            print(line.split()[1])
'''
IDLE_KB = 2500   # (0.9 MB measured; 5.6 where the room for 50,000 frames was filled in at the start)
IDLE_PAGES = 900   # (330 measured; 1,500 where all of that room was cleared at the end)


def memory(snakehead: Path, shvm: Path, out: Path) -> int:
    """The room for deep recursions takes no memory from a program that has none."""
    if not sys.platform.startswith("linux") or b"__asan_init" in shvm.read_bytes():
        print("skip memory (Linux's /proc, and no sanitizer)")
        return 0
    src, image = out / "idle.py", out / "idle.shbc"
    src.write_text(IDLE, encoding="utf-8")
    subprocess.run([str(snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, check=True)
    vm = subprocess.run([str(shvm), str(image)], capture_output=True, text=True)
    held = int(vm.stdout.strip() or 10**9)
    print(f"{'ok  ' if held <= IDLE_KB else 'FAIL'} memory of a program that does nothing: {held} KB, at most {IDLE_KB}")
    # (and at its end, which no /proc shows any more: the pages it touched in all, the system's libraries and its own code with them)
    ended = subprocess.Popen([str(shvm), str(image)], stdout=subprocess.DEVNULL)
    _, ended.returncode, used = os.wait4(ended.pid, 0)
    print(f"{'ok  ' if used.ru_minflt <= IDLE_PAGES else 'FAIL'} pages it touched to its end: {used.ru_minflt}, at most {IDLE_PAGES}")
    return int(held > IDLE_KB) + int(used.ru_minflt > IDLE_PAGES)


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
    for name, text in (("typed_edges", program(False)), ("dynamic_edges", program(True)), ("divisions", divisions(False)), ("dynamic_divisions", divisions(True)), ("operators", (ROOT / "tests" / "vm" / "cases" / "dynamic_operator_methods.py").read_text(encoding="utf-8")), ("narrow_lists", narrow_lists()), ("control", CONTROL), ("deep", DEEP), ("limits", LIMITS), ("converting", CONVERTING), ("slices", SLICES), ("read_as", READ_AS), ("dynamic_read_as", without_hints(READ_AS)),
                       # (close() of a generator is not in dynamic code yet)
                       ("dynamic_control", "# snakehead: mode=python\n" + CONTROL.replace("        c.close()\n", ""))):
        src, image = out / f"{name}.py", out / f"{name}.shbc"
        src.write_text(text)
        c = subprocess.run([str(a.snakehead), "build", "--vm", str(src), "-o", str(image)], capture_output=True, text=True)
        if c.returncode != 0:
            print(f"FAIL {name}: does not compile\n{c.stderr[-3000:]}")
            failures += 1
            continue
        # (narrow_lists imports snakehead's own module)
        py = subprocess.run([sys.executable, str(src)], capture_output=True, text=True, env={**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")})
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
        if name == "narrow_lists":
            failures += other_kinds(a.shvm, image, py.stdout)
    # where the system refuses executable memory (prctl(PR_SET_MDWE), Linux 6.3), the VM interprets
    refuse = ("import ctypes, os, sys\nif sys.platform != 'linux' or ctypes.CDLL(None).prctl(65, 1, 0, 0, 0) != 0:\n    sys.exit(77)\n"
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
    failures += classes(a.snakehead, a.shvm, out)
    failures += leaves(a.snakehead, a.shvm, out)
    failures += memory(a.snakehead, a.shvm, out)
    failures += below_and_above(a.snakehead, a.shvm, out, a.seeds)
    print("ALL OK" if failures == 0 else f"{failures} FAILED")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
