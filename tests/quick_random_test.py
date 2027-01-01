# SPDX-License-Identifier: MIT
"""Random small functions of dynamic code, which have a quick way (docs/design/quick-functions.md), against CPython.

    python tests/quick_random_test.py [--seeds A:B] [--functions N] [--release] [--jobs N] [--keep DIR]

Each program has a few classes of points, with operators, methods that call each other, one overridden below and one that stores, and many
functions made at random of what the quick way takes: arithmetic on numbers of any kind, comparisons, conditions, objects made and dropped,
items of lists and tuples, loops that add up, fields stored. Each function is called with values it was made for and with others: ints
past 64 bits, floats that have no neighbours (nan, inf, -0.0), bools, None, strs, objects of a class below, objects with a method of
their own, lists that are too short. What it gives, or the exception and its text, and what its arguments hold after it have to be CPython's.
"""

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

HEAD = '''# snakehead: mode=python
import math


class P(object):
    def __init__(self, x, y=2):
        self.x = x
        self.y = y

    def __add__(self, other):
        return P(self.x + other.x, self.y + other.y)

    def __sub__(self, other):
        if other.flat():
            return Q(self.x - other.x, self.y)
        return P(self.x - other.x, self.y - other.y)

    def __mul__(self, k):
        return P(self.x * k, self.y * k)

    def flat(self):
        return False

    def dot(self, other):
        return self.x * other.x + self.y * other.y

    def size(self):
        return math.sqrt(self.dot(self))

    def scale(self, k):
        return P(k * self.x, k * self.y)

    def unit(self):
        return self.scale(1.0 / self.size())

    def move(self, dx, dy=1):
        self.x += dx
        self.y = self.y + dy
        return self.x

    def swap(self):
        self.x, self.y = self.y, self.x

    def show(self):
        return "P", self.x, self.y


class Q(P):
    def __init__(self, x, y=0, n=7):
        super().__init__(x, y)
        self.n = n

    def flat(self):
        return True

    def dot(self, other):
        return self.x * other.x - self.n

    def show(self):
        return "Q", self.x, self.y, self.n


class Box(object):
    def __init__(self, p, q, k):
        self.p = p
        self.q = q
        self.k = k
        self.on = False
        self.link = None

    def far(self, limit):
        if self.p is None:
            return None
        return (self.p - self.q).size() > limit

    def turn(self, v):
        if v == self.k:
            self.on = not self.on
        elif self.on:
            self.link = self.p
        return self.on


def text(v, deep=2):
    if isinstance(v, (P, Box)) and deep:
        if isinstance(v, P):
            return " ".join(text(x, deep - 1) for x in v.show())
        return "Box(%s, %s, %s, %s, %s)" % (text(v.p, deep - 1), text(v.q, deep - 1), text(v.k, deep - 1), v.on, text(v.link, deep - 1))
    if isinstance(v, (list, tuple)):
        return "%s(%s)" % (type(v).__name__, ", ".join(text(x, deep - 1) if deep else "..." for x in v))
    if isinstance(v, (P, Box)):
        return "an object"
    return repr(v)


def attempt(name, f, args):
    try:
        got = text(f(*args))
    except Exception as e:
        got = type(e).__name__ if isinstance(e, TypeError) else "%s: %s" % (type(e).__name__, e)   # (a TypeError's text may differ)
    print(name, got, "|", ", ".join(text(a) for a in args))


'''

NUMBERS = ["0", "1", "2", "-3", "7", "255", "1.5", "-2.25", "0.1", "1e3", "-1.0"]
ODD = ["0.0", "-0.0", "2**62", "2**53 + 1", "-2**63", "10**25", "1e308", "-1e200", "1e-320", "float('nan')", "float('inf')", "True", "False", "None", "'a'", "'bc'", "4611686018427387903"]


class Maker:
    """The functions of one program: their parameters are a, b (numbers), p, q (points), o (a box), xs (a list of numbers or a tuple)."""

    def __init__(self, r):
        self.r = r

    def number(self, deep):
        r = self.r
        if deep <= 0 or r.random() < 0.15:
            return r.choice(["a", "b", "p.x", "p.y", "q.x", "q.y", "o.k", "o.p.x", "1", "2", "3", "0.5", "-1", "a", "b", "p.x"] + self.names)
        d = deep - 1

        def whole():   # (the compiler refuses what it sees to be a float)
            return r.choice(["a", "b", "p.x", "q.y", "o.k", "3", "xs[0]"])
        return r.choice([
            lambda: f"({self.number(d)} + {self.number(d)})", lambda: f"({self.number(d)} - {self.number(d)})",
            lambda: f"({self.number(d)} * {self.number(d)})", lambda: f"({self.number(d)} * {self.number(d)})",
            lambda: f"({self.number(d)} / {self.number(d)})", lambda: f"-{self.number(0)}", lambda: f"{self.number(0)} ** 2",
            lambda: f"({self.number(d)} // {self.number(0)})", lambda: f"({self.number(d)} % {self.number(0)})",
            lambda: f"({whole()} & {whole()})", lambda: f"({whole()} << 2)", lambda: f"({whole()} >> 1)",
            lambda: f"abs({self.number(d)})", lambda: f"min({self.number(d)}, {self.number(d)})", lambda: f"max({self.number(d)}, {self.number(0)})",
            lambda: f"{self.point(d)}.dot({self.point(d)})", lambda: f"{self.point(d)}.size()", lambda: f"{self.point(d)}.x",
            lambda: f"math.sqrt({self.number(d)})", lambda: f"xs[{r.choice(['0', '1', '-1', 'len(xs) - 1', 'b'])}]", lambda: "len(xs)",
            lambda: f"({self.number(d)} if {self.test(d)} else {self.number(d)})",
        ])()

    def point(self, deep):
        r = self.r
        if deep <= 0 or r.random() < 0.3:
            return r.choice(["p", "q", "o.p", "o.q"])
        d = deep - 1
        return r.choice([
            lambda: f"({self.point(d)} + {self.point(d)})", lambda: f"({self.point(d)} - {self.point(d)})", lambda: f"({self.point(d)} * {self.number(0)})",
            lambda: f"{self.point(d)}.scale({self.number(d)})", lambda: f"{self.point(d)}.unit()", lambda: f"P({self.number(d)}, {self.number(d)})",
            lambda: f"Q({self.number(d)})",
        ])()

    def test(self, deep):
        r = self.r
        d = deep - 1
        if deep <= 0:
            return f"{self.number(0)} {r.choice(['<', '<=', '>', '>=', '==', '!='])} {self.number(0)}"
        return r.choice([
            lambda: f"{self.number(d)} {r.choice(['<', '<=', '>', '>=', '==', '!='])} {self.number(d)}", lambda: f"({self.test(d)} and {self.test(d)})",
            lambda: f"({self.test(d)} or {self.test(d)})", lambda: f"not {self.test(0)}", lambda: f"{self.point(0)}.flat()", lambda: "o.p is None", lambda: "o.link is not None",
            lambda: f"p {r.choice(['==', '!='])} q", lambda: f"{self.number(0)} in xs", lambda: "o.on", lambda: f"o.far({self.number(0)})", lambda: "p is q" if r.random() < 0.3 else "a is None",
            lambda: f"{self.number(0)} {r.choice(['==', '!='])} {r.choice([chr(39) + 'a' + chr(39), chr(39) + 'bc' + chr(39)])}",
            lambda: f"{self.number(0)} {r.choice(['in', 'not in'])} ('a', 'bc', 2, 7)", lambda: f"{self.number(0)} in ('x', 'a', 'bc')",
        ])()

    def value(self, deep):
        r = self.r
        return r.choice([lambda: self.number(deep), lambda: self.number(deep), lambda: self.point(deep), lambda: self.test(deep),
                         lambda: f"({self.number(1)}, {self.number(1)})", lambda: "None", lambda: r.choice(["'a'", "'bc' if a else a"])])()

    def block(self, deep, indent, loop=False):
        r = self.r
        out = []
        pad = "    " * indent
        had = list(self.names)
        for _ in range(r.randint(1, 3)):
            kind = r.random()
            if kind < 0.35:
                n = r.choice(["s", "t", "u"])
                out.append(f"{pad}{n} = {self.number(deep)}")
                if n not in self.names:
                    self.names.append(n)
            elif kind < 0.45 and self.names:
                out.append(f"{pad}{r.choice(self.names)} {r.choice(['+=', '-=', '*='])} {self.number(1)}")
            elif kind < 0.65:
                out.append(f"{pad}if {self.test(1)}:")
                out += self.block(deep - 1, indent + 1, loop) if deep > 0 else [f"{pad}    return {self.value(1)}"]
                if r.random() < 0.4:
                    out.append(f"{pad}else:")
                    out += self.block(deep - 1, indent + 1, loop) if deep > 0 else [f"{pad}    return {self.value(1)}"]
            elif kind < 0.75 and indent < 3 and self.names:
                out.append(f"{pad}for {r.choice(['i in range(4)', 'i in xs', 'i in range(len(xs))', 'i in range(5, 0, -2)'])}:")
                n = r.choice(self.names)
                more = [f"{pad}    if {self.test(0)}:", f"{pad}        {r.choice(['break', 'continue', 'return i'])}"] if r.random() < 0.5 else []
                out += more + [f"{pad}    {n} {r.choice(['+=', '-=', '='])} {r.choice(['i', 'i * a', 'i + p.x', self.number(1)])}"]
            elif kind < 0.88 and not loop:
                out.append(pad + r.choice([f"p.move({self.number(1)})", f"q.move({self.number(0)}, {self.number(0)})", f"p.x = {self.number(1)}", f"o.k = {self.number(1)}", "p.swap()",
                                           f"o.turn({self.number(0)})", f"o.link = {self.point(1)}", "o.p = q", f"p.y -= {self.number(0)}"]))
            elif kind < 0.92:
                out.append(f"{pad}if {self.test(0)}:")
                out.append(pad + '    ' + r.choice(['raise ValueError(a)', "print(a, end=' ')"]))
        if not out:
            out = [f"{pad}pass"]
        self.names = had if indent > 1 else self.names
        return out

    def function(self, name):
        self.names = []
        lines = [f"def {name}(a, b, p, q, o, xs):", *self.block(2, 1), f"    return {self.value(2)}"]
        return "\n".join(lines) + "\n\n\n"


def arguments(r, odd):
    def number():
        return r.choice(ODD) if r.random() < odd else r.choice(NUMBERS)

    def point():
        k = r.random()
        if k < odd * 0.3:
            return r.choice(["None", "3", "own", "[1]"])
        return f"{'Q' if r.random() < 0.3 else 'P'}({number()}, {number()})"
    many = [number() for _ in range(r.randint(0 if odd else 2, 4))]
    xs = f"[{', '.join(many)}]" if r.random() < 0.7 else f"({', '.join(many)}{',' if many else ''})"
    return f"({number()}, {number()}, {point()}, {point()}, Box({point()}, {point()}, {number()}), {xs})"


def program(seed, functions):
    r = random.Random(seed)
    m = Maker(r)
    out = [HEAD]
    names = []
    for i in range(functions):
        names.append(f"f{i}")
        out.append(m.function(f"f{i}"))
    out.append("own = P(3, 4)\nown.size = lambda: 1000\nown.note = 'n'\n\n\ndef main():\n")
    for n in names:
        for i in range(7):
            out.append(f"    attempt('{n}.{i}', {n}, {arguments(r, 0.0 if i < 3 else 0.25)})\n")
    out.append("\n\nmain()\n")
    return "".join(out)


def one(seed, a, keep):
    with tempfile.TemporaryDirectory() as d:
        d = Path(keep) / str(seed) if keep else Path(d)
        d.mkdir(parents=True, exist_ok=True)
        src = d / f"quick{seed}.py"
        src.write_text(program(seed, a.functions), encoding="utf-8")
        want = subprocess.run([a.python, str(src)], capture_output=True, text=True, timeout=120)
        if want.returncode != 0:
            return seed, "CPython: " + want.stderr[-400:]
        build = subprocess.run([a.snakehead, "build", str(src), "--build-dir", str(d / "out"), *(["--release"] if a.release else [])], capture_output=True, text=True)
        if build.returncode != 0:
            return seed, "build: " + (build.stdout + build.stderr)[-1500:]
        exe = next(p for p in (d / "out").rglob(f"quick{seed}*") if os.access(p, os.X_OK) and p.is_file() and p.suffix in ("", ".exe"))
        got = subprocess.run([str(exe)], capture_output=True, text=True, timeout=120)
        w, g = want.stdout.splitlines(), got.stdout.splitlines()
        bad = [f"  CPython   {x}\n  Snakehead {y}" for x, y in zip(w, g) if x != y]
        if len(w) != len(g):
            bad.append(f"  {len(w)} lines, {len(g)} here (exit status {got.returncode}): {got.stderr[-300:]}")
        return seed, f"{len(bad)} lines differ\n" + "\n".join(bad[:6]) if bad else None


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--seeds", default="0:4")
    ap.add_argument("--functions", type=int, default=40)
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--jobs", "-j", type=int, default=max(1, (os.cpu_count() or 2) // 2))
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--snakehead", default=str(SNAKEHEAD))
    ap.add_argument("--keep")
    a = ap.parse_args()
    lo, hi = map(int, a.seeds.split(":"))
    failed = 0
    with ThreadPoolExecutor(a.jobs) as pool:
        for seed, why in pool.map(lambda s: one(s, a, a.keep), range(lo, hi)):
            print(f"seed {seed}: {why or 'ok'}", flush=True)
            failed += why is not None
    print(f"{hi - lo - failed} of {hi - lo} programs agree")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
