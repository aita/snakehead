# SPDX-License-Identifier: MIT
"""MIR's JIT in the VM against the interpreter (docs/design/mir-vm.md).

    python backend/vm/test.py --shvm SHVM --snakehead EXE two       # the two loops, each guard failing in turn
    python backend/vm/test.py ... same      # one object by two names: what was read before a store must not be taken again
    python backend/vm/test.py ... functions # functions that call each other and themselves, left at every depth
    python backend/vm/test.py ... methods   # methods of several classes, == of all kinds, references stored while the collector marks
    python backend/vm/test.py ... values    # calls of function values, bound methods and closures; what always raises, with a result that nothing uses
    python backend/vm/test.py ... anys      # attributes, methods and calls of values of no known type
    python backend/vm/test.py ... slices    # slices, insert, pop, sets, tuples and iterators by the functions that take values
python backend/vm/test.py ... generators # from yield to yield, by whoever takes the values
python backend/vm/test.py ... mixed     # tuples as Anys, isinstance, powers, int(), ints of 32 bits, methods of the VM's own objects
python backend/vm/test.py ... cases     # methods of a few classes that go in, `and` and `or` of fields, loops over ranges and lists as Anys
python backend/vm/test.py ... entries   # loops over dicts that change or not, and strs that grow in place
python backend/vm/test.py ... random [--seeds 200] [--first 0]  # random loops over ints and floats
    python backend/vm/test.py ... lose [--seeds 60]                 # an exit without one register must be noticed
    python backend/vm/test.py ... apart                             # `a, b = x` of all kinds of values, and loops that do it
    python backend/vm/test.py ... operators                         # a - b and a(b) of the program's own objects, NotImplemented, -x
    python backend/vm/test.py ... truths                            # `and`, `or` and `not` of fields that are truth values, asked and stored
    python backend/vm/test.py ... memory                            # what was let go of is free: the peak of a program that makes graphs
    python backend/vm/test.py ... corpus                            # the repository's own programs
"""

from __future__ import annotations

import argparse
import collections
import concurrent.futures
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
STATS = re.compile(r"mir: (\d+) loops compiled, (\d+) refused, (\d+) dropped, \d+ learnt, (\d+) guards.*\n?")
TOOK = re.compile(r"\b\d+\.\d+ m?s\b")

TWO = '''
def float_loop(n: int, x: float) -> float:
    for i in range(n):
        x = x * 0.5 + 1.25
        if x > 100.0:
            x = x - 100.0
    return x


def int_loop(n: int, a: int) -> int:
    s = 0
    i = 0
    while i < n:
        a = (a * 1103515245 + 12345) % 2147483648
        if a & 1024 == 0:
            s += a & 255
        else:
            s -= 1
        i += 1
    return s


def main() -> None:
    for k in (0, 1, 2, 3, 50, 1000):
        print(int_loop(k, 1), int_loop(k, -7), int_loop(k, 2 ** 40), int_loop(k, 2 ** 90))
        print(float_loop(k, 0.0), float_loop(k, 1e300), float_loop(k, float("nan")), float_loop(k, -5.0))


main()
'''


SAME = '''
from __future__ import annotations

G = 5


class P:
    def __init__(self, v: int, w: float) -> None:
        self.v = v
        self.u = 7
        self.w = w
        self.xs = [v, v + 1, v + 2]
        self.next: P = self


def fields(a: P, b: P, n: int) -> int:
    s = 0
    for i in range(n):
        s += a.v
        b.v = i
        s += a.v * 3 + a.u
        b.u = s & 63
        s += a.v - a.u
    return s


def one_way(a: P, b: P, n: int) -> int:
    s = 0
    for i in range(n):
        s += a.v
        if i & 3 == 1:
            b.v = i + s % 7
        s += a.v * 5
        if i & 1 == 0:
            a.u = i
        else:
            a.u = 2 * i
        s += a.u + b.u
    return s


def inner(a: P, b: P, n: int) -> float:
    s = 0.0
    for i in range(n):
        s += a.w
        for j in range(i & 3):
            s += a.w
            b.w = b.w * 0.5 + j
        s += a.w * 2.0
    return s


def lists(xs: list[int], ys: list[int], n: int) -> int:
    s = 0
    for i in range(n):
        k = i % 3
        s += xs[k] + xs[0]
        ys[k] = i
        s += xs[k] * 3 + xs[0]
        ys[-1] = s & 15
        s += xs[len(xs) - 1]
    return s


def grows(xs: list[int], ys: list[int], n: int) -> int:
    s = 0
    for i in range(n):
        s += len(xs) + xs[-1]
        ys.append(i)
        s += len(xs) * 2 + xs[-1]
    return s


def through(p: P, n: int) -> int:
    s = 0
    for i in range(n):
        s += p.v + p.next.xs[0]
        p.next.v = i
        p.next.xs = [i, s & 7]
        s += p.v * 2 + p.xs[0] + p.next.xs[1]
        p = p.next
    return s


def globals_(n: int) -> int:
    global G
    s = 0
    for i in range(n):
        s += G
        G = i & 31
        s += G * 3
    return s


def bump(a: P, i: int) -> None:
    a.v += i


def calls(a: P, b: P, n: int) -> int:
    s = 0
    for i in range(n):
        s += a.v
        bump(b, i)
        s += a.v
        if i % 5 == 4:
            b.v = -i
            t = str(a.v)
            s += len(t) + a.v
    return s


def main() -> None:
    for n in (3, 60, 400):
        for same in (True, False):
            a = P(3, 1.5)
            b = a if same else P(4, 2.5)
            a.next = b
            print(fields(a, b, n), one_way(a, b, n), inner(a, b, n), calls(a, b, n))
            print(lists(a.xs, b.xs, n), grows(a.xs, b.xs, n), through(a, n), globals_(n))
            print(a.v, a.u, a.w, a.xs[:5], b.v, b.u, b.w, b.xs[:5], G)


main()
'''


FUNCTIONS = '''
from __future__ import annotations


class Node:
    def __init__(self, v: int, left: Node | None, right: Node | None) -> None:
        self.v = v
        self.left = left
        self.right = right
        self.seen = 0

    def total(self, d: int) -> int:
        self.seen += 1
        s = self.v * d
        if self.left is not None:
            s += self.left.total(d + 1)
        if self.right is not None:
            s -= self.right.total(d + 2)
        return s

    def find(self, v: int) -> Node | None:
        if v == self.v:
            return self
        to = self.left if v < self.v else self.right
        if to is None:
            return None
        return to.find(v)


def tree(lo: int, hi: int) -> Node | None:
    if lo >= hi:
        return None
    m = (lo + hi) // 2
    return Node(m, tree(lo, m), tree(m + 1, hi))


def grows(n: int, x: int) -> int:
    if n == 0:
        return x
    r = grows(n - 1, x * 5 + 1)
    return r - n


def texts(n: int, s: str) -> str:
    if n == 0:
        return s
    t = texts(n - 1, s + str(n % 10))
    return t[1:] + "x"


def lists(n: int, xs: list[int]) -> list[int]:
    if n == 0:
        return xs
    ys = [n, len(xs)]
    zs = lists(n - 1, ys)
    zs.append(n)
    return zs


def many(a: int, x: float, b: bool, c: int, y: float, d: int, e: int, f: int, g: int, h: int, s: str, n: int) -> float:
    if n == 0:
        return a + x + (1 if b else 0) + c + y + d + e + f + g + h + len(s)
    r = many(b1(b), y, not b, a, x + 0.5, c, d, e, f, g, s + "z" if n % 7 == 0 else s, n - 1)
    return r * 0.5 + h


def b1(b: bool) -> int:
    return 3 if b else 4


def index(xs: list[int], n: int) -> int:
    if n == 0:
        return xs[len(xs) - 1]
    return index(xs, n - 1) + xs[n]


def caught(xs: list[int], n: int, at: int) -> int:
    if n == at:
        try:
            return index(xs, len(xs) + 3) + 1
        except IndexError:
            return -n
    if n == 0:
        return 0
    return caught(xs, n - 1, at) + n


def divides(n: int, k: int) -> int:
    if n == 0:
        return 100 // k
    return divides(n - 1, k - 1) + 1


def any_(x, n):
    if n == 0:
        return x
    if n % 3 == 0:
        return any_(x + 1, n - 1)
    return any_(x * 2, n - 1) - x


def ack(m: int, n: int) -> int:
    if m == 0:
        return n + 1
    if n == 0:
        return ack(m - 1, 1)
    return ack(m - 1, ack(m, n - 1))


def is_even(n: int) -> bool:
    return True if n == 0 else is_odd(n - 1)


def is_odd(n: int) -> bool:
    return False if n == 0 else is_even(n - 1)


def nothing(n: int, xs: list[float]) -> None:
    if n > 0:
        nothing(n - 1, xs)
        xs[n % len(xs)] += n * 0.25
        nothing(n - 2, xs)


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def next(self, k: int) -> int | str | float:
        self.n += 1
        if k < 0:
            return self.next(k + 1)
        return "s" if k == 77 else 1.5 if k == 78 else k


def counted(c: Counter, n: int, at: int) -> int:
    # (what a call gives is another kind of thing now and then: the call is not made again)
    t = 0
    for i in range(n):
        x = c.next(77 if i == at else 78 if i == at + 3 else i % 50)
        if isinstance(x, int):
            t += x
        if c.next(-2 if i % 7 else 78) == 0:
            t += 1
    return t


def deep(n: int) -> int:
    global deepest
    deepest = n
    return deep(n + 1) + 1


deepest = 0


def main() -> None:
    for k in range(4):
        t = tree(0, 60 + k)
        assert t is not None
        print(t.total(1), t.seen, [n.v if n is not None else -1 for n in [t.find(i * 7) for i in range(12)]])
        print(grows(10 * k, 3), grows(15 + k, 2 ** 45), grows(40, -1))
        print(texts(30, "ab"), lists(20 + k, [1, 2]))
        print(many(1, 0.5, True, 2, 1.25, 3, 4, 5, 6, 7, "q", 25 + k), index([1, 2, 3, 4, 5], 4), caught([1, 2, 3], 20, k * 5))
        print(any_(3, 11), any_(1.5, 9 + k), any_(2 ** 44, 12), ack(2, 5 + k), is_even(50 + k))
        xs = [0.5, 1.5, 2.5]
        nothing(9 + k, xs)
        print(xs)
        c = Counter()
        print(counted(c, 60, 10 + 9 * k), c.n)
        for d in (5, 30):
            try:
                print(divides(d, 30))
            except ZeroDivisionError as e:
                print(e)
        try:
            deep(0)
        except RecursionError:
            print("deep", deepest)
    keep: list[Node | None] = []
    for k in range(60):
        keep.append(tree(0, 200))
        if len(keep) > 7:
            keep.pop(0)
    print(sum([n.total(1) for n in keep if n is not None]))
    print(divides(30, 30))  # (and the traceback)


main()
'''


METHODS = '''
from __future__ import annotations


class Shape:
    def __init__(self, k: int) -> None:
        self.k = k
        self.name: str | None = None
        self.kids: list[Shape] = []
        self.any: int | str | None = None

    def __eq__(self, o: object) -> bool:
        if not isinstance(o, Shape):
            return NotImplemented
        return self is o

    def __hash__(self) -> int:
        return 7

    def area(self, d: int, x: float) -> float:
        return self.k * x + d

    def same(self, o: Shape) -> bool:
        return self.k == o.k

    def label(self) -> str | None:
        return self.name

    def grow(self, d: int) -> Shape:
        c = self.made(d)
        self.kids.append(c)
        if d > 0:
            c.grow(d - 1)
            self.kids[0] = c.grow(d - 1)
        c.name = self.name
        return c

    def made(self, d: int) -> Shape:
        return Shape(d)


class Square(Shape):
    def area(self, d: int, x: float) -> float:
        if d <= 0:
            return x
        return self.area(d - 1, x * 0.5) + super().area(d, x)

    def made(self, d: int) -> Shape:
        return Round(d, 0.5) if d % 2 else Square(d)


class Round(Shape):
    def __init__(self, k: int, r: float) -> None:
        super().__init__(k)
        self.r = r

    def area(self, d: int, x: float) -> float:
        if d == 7:
            raise ValueError("seven " + str(self.k))
        return self.r * x

    def label(self) -> str | None:
        return "round" if self.k % 3 else None

    def __eq__(self, o: object) -> bool:
        if not isinstance(o, Round):
            return NotImplemented
        return self.k == o.k

    def __hash__(self) -> int:
        return self.k


def areas(xs: list[Shape], n: int) -> float:
    s = 0.0
    for i in range(n):
        o = xs[i % len(xs)]
        kept = i
        s += o.area(i % 9, s * 0.25) + kept
        if o.same(xs[0]):
            s -= 1.5
    return s


def count(o: Shape) -> int:
    n = 1
    for c in o.kids:
        n += count(c)
    return n


def texts(o: Shape, words: list[str], w: str | None) -> int:
    n = 0
    for x in words:
        if x == o.label():
            n += 1
        if w == x:
            n += 10
        if x != w:
            n += 100
        if x != "a" and x == words[0]:
            n += 1000
        o.any = x if n % 2 else n
        if o.any == x:
            n += 10000
        if o.any == n:
            n += 100000
        if o.any is not None and o.any != w:
            n += 1000000
    return n


def alike(xs: list[Shape], o: Shape | None) -> int:
    n = 0
    for x in xs:
        if x == o:
            n += 1
        if o != x:
            n += 100
    return n


def tried(o: Shape, n: int) -> str:
    try:
        return str(o.area(n, 2.0))
    except ValueError as e:
        return str(e)


def main() -> None:
    xs: list[Shape] = [Shape(3), Square(4), Shape(5), Square(3)]
    words = ["a", "", "abcdefgh", "abcdefghi", "abcdefghj", "round", "aé", "a" * 40, "b", "abcdefg", chr(233) * 9]
    for turn in range(5):
        print(areas(xs, 40), areas(xs[:1], 8), areas([Square(2), Round(9, 0.5)], 7))
        for w in ["a", "", None, "abcdefghi", "a" * 39 + "a", "é" * 9, "abcdefgx"]:
            print([texts(o, words + ["".join(["ab", "cdefgh"])], w) for o in (xs[0], Round(4, 1.0), Round(3, 1.0))], end=" ")
        print(alike(xs, xs[1]), alike([Round(1, 0.5), Round(2, 1.5), xs[0]], Round(2, 3.0)), alike(xs, None))
        print([tried(o, n) for o in (Round(5, 1.5), Square(1), Shape(2)) for n in (3, 7)])
        xs.append(Round(turn, 1.25))
        root = Square(1)
        root.name = "n" + str(turn)
        root.grow(5 + turn)
        print(count(root), len({c.name for c in root.kids}))
        if turn == 3:
            xs.pop()
            xs.pop()
    for k in range(12):
        root = Square(k)
        root.grow(8)
        print(count(root), end=" ")
    print(areas([Square(2), Round(9, 0.5)], 40))  # (and the traceback)


main()
'''


VALUES = '''
from __future__ import annotations

from collections.abc import Callable
from typing import Any


class P:
    kind = "p"

    def __init__(self, v: int, w: float) -> None:
        self.v = v
        self.w = w
        self.o: int | None = None
        self.z: Any = v
        self.next: P | None = None

    def add(self, k: int) -> int:
        self.v += k
        return self.v

    def mix(self, x: float, s: str = "s") -> float:
        self.w = self.w + x
        return self.w + len(s)

    def none(self) -> None:
        self.o = self.v if self.o is None else None

    def itself(self) -> P:
        return self

    def fails(self, k: int) -> int:
        if k % 7 == 3:
            raise ValueError(k)
        return k * self.v


class Q(P):
    kind = "q"

    def add(self, k: int) -> int:
        self.v = self.v * 3 % 1000003 + k
        return -self.v


# function values
def double(x: int) -> int:
    return x * 2


def halves(x: int) -> int:
    if x == 13:
        raise KeyError(x)
    return x // 2


def real(x: float) -> float:
    return x * 1.5


def far(x: int) -> int:
    return x + 2**61 + 2**60


def quiet(x: int) -> None:
    global seen
    seen += x


seen = 0


def applied(f: Callable[[int], int], n: int) -> int:
    t = 0
    for i in range(n):
        t += f(i)
    return t


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x))


def each(f: Callable[[int], None], n: int) -> None:
    for i in range(n):
        f(i)


def floats(f: Callable[[float], float], n: int) -> float:
    t = 0.0
    for i in range(n):
        t += f(t * 0.25)
    return t


def folded(f: Callable[[int, int], int], xs: list[int]) -> int:
    t = xs[0]
    for x in xs:
        t = f(t, x)
    return t


def adder(k: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + k

    return add


def counter() -> Callable[[int], int]:
    n = 0

    def count(x: int) -> int:
        nonlocal n
        n += x
        return n

    return count


def caught(f: Callable[[int], int], n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += f(i)
        except KeyError:
            t += 1000
    return t


# what always raises, inlined, and whose result nothing uses
def divides(p: P, by: int) -> int:
    p.v += 2**61
    n = 7 // by
    p.v = min(p.v, 100)
    return n


def attempt(p: P, what: int) -> str:
    try:
        if what == 1:
            divides(p, 0)
        else:
            divides(p, 2)
    except ZeroDivisionError as e:
        return type(e).__name__
    return "-"


def powers(xs: list[float], n: int) -> list[float]:
    out = [0.0] * 15
    for i in range(n):
        x = xs[i % len(xs)] + i * 0.37
        out[0] += x ** -1.5
        out[1] += x ** 1.5
        out[2] += x ** 0.5
        out[3] += x ** -0.5
        out[4] += x ** -1.0
        out[5] += x ** 3.0
        out[6] += x ** -4.0
        out[7] += x ** 2.5
        out[8] += x ** 4.5
        out[9] += x ** 0.3
        out[10] += x ** (i % 11 * 0.5 - 2.5)
        out[11] += (x * 1e-30) ** 1.5
        out[12] += (x * 1e30) ** -1.5
        out[13] += x ** 0.0
        out[14] += x ** 2.0
    return out


def main() -> None:
    print(powers([1.0, 2.0, 0.001, 123.456, 4.0, 0.0625], 400))
    print(powers([0.1, 3.0], 40))
    for turn in range(3):
        p, q = P(3, 0.5), Q(4, 1.5)
        print(applied(double, 40), applied(halves, 13), applied(adder(3), 40), applied(counter(), 40), applied(p.add, 20), applied(q.add, 20))
        print(applied(far, 12), applied(lambda x: x * x, 30), applied(lambda x: x + turn, 30), twice(far, 1), twice(halves, 100), twice(p.add, 2))
        each(quiet, 30)
        each(lambda x: None, 30)
        print(seen, floats(real, 20), floats(lambda x: x + 1.0, 20), floats(lambda x: 0.5, 5))
        print(folded(lambda a, b: a * b % 1000 + 1, [3, 4, 5, 6] * 8), folded(lambda a, b: max(a, b), [3, 9, 5]), folded(lambda a, b: a + b * 2**58, [1, 2, 3] * 5))
        print([caught(f, 30) for f in (double, halves, adder(1), halves)])
        h = P(0, 0.0)
        print([attempt(h, k % 3) for k in range(24)], h.v)


main()
'''


ANYS = '''
# snakehead: mode=python
from __future__ import annotations

from collections.abc import Callable
from typing import Any


class P:
    kind = "p"

    def __init__(self, v: int, w: float) -> None:
        self.v = v
        self.w = w
        self.o: int | None = None
        self.z: Any = v
        self.next: P | None = None

    def add(self, k: int) -> int:
        self.v += k
        return self.v

    def mix(self, x: float, s: str = "s") -> float:
        self.w = self.w + x
        return self.w + len(s)

    def none(self) -> None:
        self.o = self.v if self.o is None else None

    def itself(self) -> P:
        return self

    def fails(self, k: int) -> int:
        if k % 7 == 3:
            raise ValueError(k)
        return k * self.v


class Q(P):
    kind = "q"

    def add(self, k: int) -> int:
        self.v = self.v * 3 % 1000003 + k
        return -self.v


class R:
    """The same names, and other types under them."""

    def __init__(self) -> None:
        self.v = 1.5
        self.w = 2
        self.o = "o"
        self.z: Any = None

    def add(self, k):
        self.v += k
        return self.v if self.v < 1000 else "far"

    def mix(self, x):
        self.w += 2**59
        return self.w


class Raw:
    def __init__(self) -> None:
        self.a = 0

    def get(self):
        return self.a

    def put(self, a):
        self.a = a
        return self


# an Any's attributes
def reads(o, n):
    t = 0
    for i in range(n):
        t = t + o.v
        t = t + o.w
        if o.z is None:
            t += 1
    return t


def writes(o, p: P, n: int):
    """`o` may be `p`: what was read of one is read again behind a store in the other."""
    t = 0
    for i in range(n):
        a = p.v
        o.v = a + 1
        b = p.v
        o.z = b
        c: Any = p.z
        p.v = b + 2
        t = t + a + b + c + o.v
    return t


def wrong(o, k):
    """A value that the field does not take, and a name that is not there."""
    out = ""
    for i in range(12):
        try:
            if i % 4 == k:
                o.v = "text"
            elif i % 4 == k + 1:
                o.nothing = i
                out += str(o.nothing)
            else:
                out += str(o.missing)
        except (TypeError, AttributeError) as e:
            out += type(e).__name__[0]
    return out


# an Any's methods
def calls(o, n):
    t = 0
    for i in range(n):
        x = o.add(i)
        t = x if isinstance(x, str) else t + x
        if isinstance(t, str):
            t = 0
        t += o.mix(0.5)
    return t


def odd(o, xs):
    """Arguments that the method does not take, or takes as another type."""
    out = ""
    for x in xs:
        try:
            out += f"{o.add(x)} "
        except TypeError:
            out += "T "
        try:
            out += f"{o.mix(x)} "
        except TypeError:
            out += "t "
        try:
            out += f"{o.mix(x, 'four')} "
        except TypeError:
            out += "u "
    return out


def raising(o, n):
    t = 0
    for i in range(n):
        try:
            t += o.fails(i)
        except ValueError as e:
            t -= int(str(e))
        o.none()
        if o.itself() is o:
            t += 1
    return t


def untyped(o, n):
    for i in range(n):
        o = o.put(o.get() + i)
        if i % 5 == 0:
            o.put(o.get() + 0.5)
    return o.get()


def tree(o, d):
    if d == 0:
        return o.add(1)
    return tree(o, d - 1) + tree(o, d - 1)


def double(x: int) -> int:
    return x * 2


def halves(x: int) -> int:
    if x == 13:
        raise KeyError(x)
    return x // 2


def real(x: float) -> float:
    return x * 1.5


def far(x: int) -> int:
    return x + 2**61 + 2**60


def any_called(f, n, x):
    t = 0
    for i in range(n):
        try:
            t = t + f(x)
        except TypeError:
            t = t + 1
        except KeyError:
            t = t + 2
    return t


def hidden(o, n):
    """An object is given an attribute of the method's name while the loop runs."""
    t = 0
    for i in range(n):
        if i == n // 2:
            try:
                o.add = double
            except (TypeError, AttributeError) as e:
                t += 5
        t += o.add(i)
    return t


# what a register holds is not known where ways meet, and the loop is left behind them
def meets(n: int, o):
    t = 0
    for i in range(n):
        match i % 4:
            case 0:
                x = i * 2
                t += x
            case 1:
                y = "text" * (i % 3)
                t += len(y)
            case 2:
                z = o.v
                t += 1 if z == 3 else 2
            case _:
                w = i * 0.5
                t += int(w)
        if [i % 3, 1] == [t % 3, 1]:
            t += 1
    return t


# as many types as the numbers of the operations reach
class T0:
    def __init__(self, n):
        self.n = n
        self.f = n * 0.5
        self.b = n % 2 == 0
        self.o = None
        self.t: T0 | None = None

    def me(self):
        return self


class T1(T0):
    k1 = 1


class T2(T0):
    k2 = 2


class T3(T0):
    k3 = 3


class T4(T0):
    k4 = 4


class T5(T0):
    k5 = 5


class T6(T0):
    k6 = 6


class T7(T0):
    k7 = 7


class T8(T0):
    k8 = 8


class T9(T0):
    k9 = 9


class T10(T0):
    k10 = 10


class T11(T0):
    k11 = 11


class T12(T0):
    k12 = 12


class T13(T0):
    k13 = 13


class T14(T0):
    k14 = 14


class T15(T0):
    k15 = 15


class T16(T0):
    k16 = 16


class T17(T0):
    k17 = 17


class T18(T0):
    k18 = 18


class T19(T0):
    k19 = 19


class T20(T0):
    k20 = 20


class T21(T0):
    k21 = 21


class T22(T0):
    k22 = 22


class T23(T0):
    k23 = 23


class T24(T0):
    k24 = 24


class T25(T0):
    k25 = 25


class T26(T0):
    k26 = 26


class T27(T0):
    k27 = 27


class T28(T0):
    k28 = 28


class T29(T0):
    k29 = 29


class T30(T0):
    k30 = 30


class T31(T0):
    k31 = 31


class T32(T0):
    k32 = 32


class T33(T0):
    k33 = 33


def bodies():
    return [T0(0), T3(3), T6(6), T9(9), T12(12), T15(15), T18(18), T21(21), T24(24), T27(27), T30(30), T33(33)]


def as1(x: T1) -> int:
    return x.n + 1


def as3(x: T3) -> int:
    return x.n + 3


def as5(x: T5) -> int:
    return x.n + 5


def as7(x: T7) -> int:
    return x.n + 7


def as9(x: T9) -> int:
    return x.n + 9


def as11(x: T11) -> int:
    return x.n + 11


def as13(x: T13) -> int:
    return x.n + 13


def as15(x: T15) -> int:
    return x.n + 15


def as17(x: T17) -> int:
    return x.n + 17


def as19(x: T19) -> int:
    return x.n + 19


def as21(x: T21) -> int:
    return x.n + 21


def as23(x: T23) -> int:
    return x.n + 23


def as25(x: T25) -> int:
    return x.n + 25


def as27(x: T27) -> int:
    return x.n + 27


def as29(x: T29) -> int:
    return x.n + 29


def as31(x: T31) -> int:
    return x.n + 31


def as33(x: T33) -> int:
    return x.n + 33


def types(xs, n):
    t = 0
    for i in range(n):
        x = xs[i % len(xs)]
        t += x.n
        t += x.f
        t += 1 if x.b else 2
        x.f = x.f + 0.5
        x.b = i % 3 == 0
        x.n = x.n + 1
        x.o = x if x.o is None else None
        if x.me() is x:
            t += 1
        if x.o is not xs[0]:
            t += 1
        x.t = xs[0] if x.t is None else None
        x.t = x
    return t


# functions that have no unit, called by ones that have
def gives(n):
    yield n
    yield n + 1


def no_unit(o, i):
    t = 0
    for x in gives(i):
        t += x + o.v
    if i % 11 == 7:
        raise ValueError(str(i))
    return t


def back(o, i):
    """It has none, and calls one that has."""
    return sum([x for x in gives(i)]) + (deeper(o, i - 1) if i > 0 else 0)


def deeper(o, i):
    return o.add(0) + back(o, i)


def without(o, n):
    t = 0
    for i in range(n):
        try:
            t += no_unit(o, i)
        except ValueError as e:
            t += len(str(e))
        t += back(o, i % 40)
    return t


# a list's items, by ints and by others
def items(xs, n):
    t = 0
    for i in range(n):
        try:
            xs[i % 7] = xs[(i + 1) % 5] + 1
            t += xs[-1] if i % 5 == 0 else xs[i % 6]
        except (IndexError, TypeError) as e:
            t += 100
    return t


def mixed(xs, n):
    """The places meet a number first, and later others."""
    t = 0
    for i in range(n):
        x = xs[0 if i < n // 2 else i % len(xs)]
        if x == 1:
            t += 1
        elif x is None:
            t += 2
        elif isinstance(x, str):
            t += len(x)
        else:
            t += x
    return t


# a parameter whose values' classes have a common one above them, each function using it as its own
class Rec:
    def zero(self):
        return 0


class RecA(Rec):
    def __init__(self):
        self.a = 1
        self.b = 2


class RecB(Rec):
    def __init__(self):
        self.p = None
        self.q = 0.5
        self.r = False


class RecC(RecA):
    def __init__(self):
        self.a = 5
        self.b = 6
        self.c = None


class Task:
    def __init__(self, fn, rec):
        self.fn = fn
        self.rec = rec

    def run(self, n):
        return self.fn(n, self.rec)


def task_a():
    def fn(n, r):
        r.a = r.a + n
        r.b = r.a % 7
        if r.b == 3:
            r.a = 2**61 + n
        return r.a + r.zero()

    return Task(fn, RecA())


def task_b():
    def fn(n, r):
        r.q = r.q + 0.5
        r.r = not r.r
        r.p = r if r.p is None else None
        return (2 if r.r else 1) + (1 if r.p is r else 0)

    return Task(fn, RecB())


def task_c():
    def fn(n, r):
        r.c = r if n % 3 else None
        r.b = r.b + n
        return r.b if r.c is None else r.c.a

    return Task(fn, RecC())


def runs(n):
    ts = [task_a(), task_b(), task_c(), task_a()]
    out = [0, 0, 0, 0]
    for i in range(n):
        out[i % 4] = out[i % 4] % 1000003 + ts[i % 4].run(i)
    return (out, ts[0].rec.b, ts[1].rec.q, ts[2].rec.b)


def main() -> None:
    for turn in range(3):
        p, q, r, s = P(3, 0.5), Q(4, 1.5), R(), Raw()
        for o in (p, q, r, p):
            print(reads(o, 20), calls(o, 20), reads(o, 5))
        print(writes(p, p, 12), writes(q, p, 12), writes(r, p, 12), p.v, q.v, r.v, p.z, q.z)
        for o in (P(5, 0.5), Q(6, 0.5), R()):
            print(wrong(o, 0), wrong(o, 1), wrong(o, 2))
        print(odd(P(1, 0.5), [1, True, 2**65, 1.5, 2**40]), odd(Q(1, 0.5), ["a", 3, None, 4]), odd(R(), [1, 2.5, True, 2**70]))
        print(raising(p, 30), raising(q, 30), p.o, q.o)
        print(untyped(s, 40), untyped(Raw(), 3))
        print(tree(p, 6), tree(r, 5), tree(q, 6), p.v, q.v)
        for f in (double, halves, real, far, p.add, q.mix):
            print(any_called(f, 6, 4), any_called(f, 6, 13), any_called(f, 6, 2.5), any_called(f, 6, "x"), any_called(f, 6, True))
        print(hidden(P(1, 1.0), 20), hidden(R(), 20))
        print(meets(60, p), meets(60, r), meets(60, P(3, 0.0)))
        print(types([T0(1), T1(2)], 60), types(bodies(), 60), types([T9(1)], 30))
        ts = [T21(3), T33(1), T21(4)]
        print(sum([as21(x) for x in ts if isinstance(x, T21)]), [as33(ts[1]) for _ in range(5)], as27(T27(1)), as23(T23(2)))
        print(without(P(1, 0.5), 60), without(q, 25))
        print(items([1, 2, 3, 4, 5], 40), items([1, 2.5, 3, 4, 5, 6, 7], 40), items([1, "a", 3], 30))
        print(runs(120))
        print(mixed([1, None, "abc", 2.5, True, 7], 60), mixed([1, 1], 30))


main()
'''


MAKES = '''
from __future__ import annotations

from typing import Any


class Empty:
    pass


class One:
    def __init__(self, x: int) -> None:
        self.x = x


class Many:
    def __init__(self, k: int) -> None:
        self.a = k
        self.b = k * 0.5
        self.c = "s" + str(k & 3)
        self.d: Many | None = None
        self.e = k & 1 == 0
        self.f = [k, k + 1]
        self.g = (k, "t")
        self.h: list[Any] = [k, None]
        self.i = k + 1
        self.j = k + 2
        self.l = k + 3
        self.m = k + 4
        self.n = k + 5

    def total(self) -> int:
        return self.a + self.f[1] + len(self.c) + self.g[0] + len(self.h) + self.i + self.j + self.l + self.m + self.n + (1 if self.e else 0)


class More(Many):
    def __init__(self, k: int) -> None:
        super().__init__(k)
        self.o = k + 6
        self.p = k + 7
        self.q = k + 8


class Failed(Exception):
    def __init__(self, code: int) -> None:
        super().__init__("failed", code)
        self.code = code


class Node:
    def __init__(self, left: Node | None, right: Node | None, v: int) -> None:
        self.left = left
        self.right = right
        self.v = v


def tree(d: int, v: int) -> Node:
    if d == 0:
        return Node(None, None, v)
    return Node(tree(d - 1, v * 2), tree(d - 1, v * 2 + 1), v)


def total(t: Node | None) -> int:
    return 0 if t is None else t.v + total(t.left) + total(t.right)


def objects(n: int) -> int:
    kept: list[Many | None] = [None] * 64
    ones: list[One] = []
    last = Empty()
    s = 0
    for i in range(n):
        m = Many(i)
        if i % 3 == 0:
            m = More(i)
        m.d = kept[i & 63]
        if m.d is not None:
            s += m.d.total()
            m.d.d = None
        kept[i & 63] = m
        ones.append(One(i))
        e = Empty()
        if e is last:
            s += 1
        last = e
        if len(ones) > 50:
            s += ones[7].x + ones[-1].x
            ones = [ones[3], ones[-1]]
    for k in kept:
        if k is not None:
            s += k.total()
            if isinstance(k, More):
                s += k.o + k.p + k.q
    return s


def two_names(n: int, at: One) -> int:
    """One object by two names, made here: what is written by the one is read by the other."""
    s = 0
    for i in range(n):
        a = One(i)
        b = a if i & 1 else at
        a.x = 5
        b.x = i + 7
        s += a.x * 3 + b.x
        xs = [i, 1]
        ys = xs if i & 2 else [3, 4]
        xs[0] = 5
        ys[0] = i
        ys.append(2)
        s += xs[0] + len(xs) * 10 + ys[0]
    return s


def ints(n: int) -> int:
    s = 0
    last = [0]
    for i in range(n):
        a: list[int] = []
        b = [i]
        c = [i, i + 1, i + 2]
        d = [i, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]
        e = [i, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14]
        for k in range(i & 7):
            a.append(k)
            b.append(k)
            c.append(k)
            d.append(k)
        s += len(a) + sum(b) + sum(c) + sum(d) + sum(e) + last[0]
        last = c if i & 1 else d
    return s


def others(n: int) -> str:
    x = 0.0
    words: list[str] = ["a", "b"]
    k = 0
    for i in range(n):
        f = [x, 1.5, i * 0.25]
        f.append(2.0)
        x = f[0] * 0.5 + f[1] + f[3]
        k += len(f)
        w = ["x", words[-1], str(i & 15)]
        w.append(w[1][:3])
        words = [w[2], w[3] + "y"] if i % 5 else ["c", "d"]
    return f"{x:.6f} {k} {words}"


def rest(n: int) -> int:
    k = 0
    for i in range(n):
        t = [i & 1 == 0, True, False]
        t.append(i & 3 == 0)
        big = [i * 4611686018427387904, i]
        k += t.count(True) + big[0] % 1000003 + big[1]
    return k


def raises(n: int) -> int:
    s = 0
    for i in range(n):
        try:
            if i % 7 == 3:
                raise Failed(i)
            s += len([i, i])
        except Failed as e:
            s += e.code + len(e.args)
    return s


def main() -> None:
    for n in (0, 1, 30, 1500):
        print(objects(n), two_names(n, One(1)), ints(n), others(n))
        print(raises(n), rest(n))
    for d in range(9):
        print(total(tree(d, 1)))


main()
'''


# (compiled as dynamic code)
MAKES_ANYS = '''
class Many:
    def __init__(self, k):
        self.a = k
        self.b = k * 0.5
        self.c = "s" + str(k & 3)
        self.d = None
        self.e = k & 1 == 0
        self.f = [k, k + 1]
        self.g = (k, "t")
        self.h = [k, None]
        self.i = k + 1
        self.j = k + 2
        self.l = k + 3
        self.m = k + 4
        self.n = k + 5

    def total(self):
        return self.a + self.f[1] + len(self.c) + self.g[0] + len(self.h) + self.i + self.j + self.l + self.m + self.n + (1 if self.e else 0)


def anys(n, y):
    held = [None] * 16
    for i in range(n):
        a = [i, 1.5, None, "s", y, True]
        a.append(held[(i + 5) & 15] is None)
        b = [a, [i], held[i & 7]]
        if b[2] is not None and i & 8:
            b[2] = len(b[2])
        held[i & 15] = b
    return [len(h) if h is not None else -1 for h in held]


def times(n, y, none):
    out = [0, 0, 0, 0, 0, 0, 0, 0]
    for i in range(n):
        a = [None] * 4
        b = [i] * 3
        c = [0.5] * 14
        d = ["w"] * 15
        e = [False] * 5
        f = [y] * 2
        g = [i] * (i % 40 - 3)
        h = [7] * 0
        b[1] = 5
        c.append(1.0)
        f.append(i)
        h.append(i)
        out[0] += len(a) + (1 if a[3] is None else 0)
        out[1] += sum(b)
        out[2] += int(sum(c) * 2)
        out[3] += len("".join(d))
        out[4] += e.count(False)
        out[5] += len(f) + (1 if f[1] is y else 0)
        out[6] += sum(g)
        out[7] += h[0]
    return out


def untyped(n, x):
    out = []
    for i in range(n):
        p = Many(i)
        out = [p, out[:2], [x] * 3, [x, i], [None] * (i & 3)]
    return len(out), len(out[1]), out[2], out[3], out[4], out[0].total()


def extra(n):
    s = 0
    for i in range(n):
        p = Many(i)
        p.extra = i
        s += p.extra
    return s


def main():
    print(extra(300))
    for n in (1, 2, 30, 1500):
        print(anys(n, "z"), anys(n, [1]), times(n, None, None), times(n, 2**70, None))
        print(untyped(n, 1.25), untyped(n, "u"))


main()
'''


OBJECTS = """
G = 3
H: P | None = None


class P:
    def __init__(self, v: int, w: float, b: bool, o: int | None) -> None:
        self.v = v
        self.w = w
        self.b = b
        self.o: int | None = o
        self.big = 2 ** (v * 20)
        self.z: Any = None
        if v < 3:
            self.z = w if b else v
        self.next: P | None = None

    def m(self, i: int) -> int:
        if i > 1 << 40:
            raise ValueError("far")
        return self.v + i

    def set(self, i: int) -> None:
        self.v = i
        self.big = self.big + i

    def h(self, x: float) -> float:
        return self.w + x


class Q(P):
    def __init__(self, v: int) -> None:
        super().__init__(v, 2.5, True, None)
        self.more = v

    def h(self, x: float) -> float:
        self.more += 1
        return x * 0.5


def said(z: Any) -> str:
    if isinstance(z, float):
        return repr(z)
    return str(z % 1000000007) if isinstance(z, int) else "None"


def make() -> list[P]:
    ps: list[P] = [P(1, 0.5, True, None), P(2, 1.5, False, 7), Q(3), P(4, -0.0, False, 2 ** 50)]
    ps[1].next = ps[0]
    ps[2].next = ps[1]
    return ps
"""


class Program:
    """Loops in loops over three ints and three floats, whose values reach a small int's limits."""

    def __init__(self, r: random.Random, lists: bool = False, dynamic: bool = False, objects: bool = False, calls: bool = False) -> None:
        self.r = r
        self.calls = calls
        self.objects = objects
        self.dynamic = dynamic
        self.lists = lists
        self.out: list[str] = []
        self.loops = 0

    def line(self, depth: int, text: str) -> None:
        self.out.append("    " * depth + text)

    def index(self) -> str:
        return self.r.choice(["k % 8", "i0 % 8", "i1 & 7", "3", "k", "-1", "i2", "(k + 1) % 8"])

    def helper(self, j: int) -> None:
        """A function that the loops call, of ints or of floats: short, and it may call those before it, raise, or store."""
        r = self.r

        def some(floats: bool) -> str:
            if floats:
                return r.choice(["x0", "a.w", "x0 * 0.5", "a.w - x0", "1.5", "a.h(x0)", "float(i1 & 255)", *([f"f{j - 1}(i1, i0 & 1023, x0, a, p)"] if j else [])])
            return r.choice(["i0", "i1", "i0 + i1", "i0 - 3", "i1 & 1023", "a.v", "i0 * i1 % 1000003", "a.m(i0)", "G", "7", *([f"g{j - 1}(i1, a.v, x0, a, p)"] if j else [])])

        def test() -> str:
            return r.choice(["i0 < i1", "x0 > a.w", "p is None", "p is a", "a.b", "i0 % 3 == 0", "a.o is not None", f"{some(False)} >= {some(False)}"])

        for kind in ("g", "f"):
            floats = kind == "f"
            self.line(0, f"def {kind}{j}(i0: int, i1: int, x0: float, a: P, p: P | None) -> {'float' if floats else 'int'}:")
            for _ in range(r.randint(0, 3)):
                n = r.randrange(9)
                if n < 3:
                    self.line(1, r.choice([f"i0 = {some(False)}", f"i1 = {some(False)}", f"x0 = {some(True)}"]))
                elif n < 5:
                    self.line(1, f"if {test()}:")
                    self.line(2, f"return {some(floats)}")
                elif n == 5:
                    self.line(1, r.choice(["a.v = i0", "a.w = x0", "a.set(i0 & 65535)", "a.next = p", "a.b = i0 > 5"]))
                elif n == 6:
                    self.line(1, "if p is not None:")
                    self.line(2, r.choice(["i0 += p.v", "a = p", "x0 = p.w", "p = p.next"]))
                elif n == 7:
                    self.line(1, f"if {test()} and i0 % 7 == 1:")
                    self.line(2, "raise ValueError(str(i0 % 1000003))")
                else:
                    self.line(1, "for k in range(i1 & 3):")
                    self.line(2, "i0 += k")
            self.line(1, f"return {some(floats)}")
            self.line(0, "")
            self.line(0, "")

    def int_(self, d: int) -> str:
        r = self.r
        if self.calls and d > 0 and r.random() < 0.12:
            return f"g{r.randrange(3)}({self.int_(d - 1)}, {r.choice(['i1', 'k', '5'])}, x0, a, {r.choice(['p', 'a', 'None'])})"
        if self.dynamic and d > 0 and r.random() < 0.12:
            return r.choice([self.float_(d - 1), f"gs[{self.index()}]", f"(i0 / {r.choice([2, 4, 3])})", f"({self.int_(d - 1)} // 7)"])
        if self.lists and d > 0 and r.random() < 0.15:
            return r.choice([f"ns[{self.index()}]", "len(fs)", "len(ns)"])
        if self.objects and d > 0 and r.random() < 0.2:
            return r.choice(["a.v", "a.v", "a.big", "ps[k & 3].v"])
        if d <= 0 or r.random() < 0.25:
            return r.choice(["i0", "i1", "i2", "k", "n", str(r.choice([0, 1, 2, 3, 5, 100, 1 << 20, 1 << 33, 2147483647]))])
        k = r.randrange(12)
        a, b = self.int_(d - 1), self.int_(d - 1)
        if k < 7:
            return f"({a} {'+-*'[k % 3]} {b})"
        if k < 9:
            return f"({a} % {r.choice([2, 8, 1024, 2147483648, 1 << 40])})"
        if k == 9 and r.random() < 0.2:
            return f"({a} // 3)"
        return f"({a} {r.choice('&|^')} {b})"

    def float_(self, d: int) -> str:
        r = self.r
        if self.lists and d > 0 and r.random() < 0.25:
            return f"fs[{self.index()}]"
        if self.objects and d > 0 and r.random() < 0.2:
            return "a.w"
        if d <= 0 or r.random() < 0.3:
            return r.choice(["x0", "x1", "x2", "0.5", "1.0", "-2.0", "1e-3"])
        k = r.randrange(8)
        if k < 6:
            return f"({self.float_(d - 1)} {'+-*'[k % 3]} {self.float_(d - 1)})"
        return f"(-{self.float_(d - 1)})" if k == 6 else f"float({r.choice(['k', 'i0 % 1024', 'i1 & 255'])})"

    def cond(self) -> str:
        if self.lists and self.r.random() < 0.3:
            return self.r.choice([f"bs[{self.index()}]", f"not bs[{self.index()}]"])
        if self.objects and self.r.random() < 0.4:
            return self.r.choice(["p is None", "p is not None", "p is q", "a is p", "a is not ps[k & 3]", "a.b", "not a.b", "a.o is None", "a.o is not None", "a.next is p"])
        op = self.r.choice(["<", "<=", ">", ">=", "==", "!="])
        if self.r.random() < 0.6:
            return f"{self.int_(1)} {op} {self.int_(1)}"
        return f"{self.float_(1)} {op} {self.float_(1)}"

    def statement(self, depth: int, left: int) -> None:
        r = self.r
        if self.lists and r.random() < 0.3:
            self.line(depth, r.choice([f"fs[{self.index()}] = {self.float_(1)}", f"bs[{self.index()}] = {self.cond()}", f"bs[{self.index()}] = True",
                                       f"ns[{self.index()}] = i1 % 1024", "fs, gs = gs, fs"]))
            return
        if self.calls and r.random() < 0.3:
            some = ["a = P(i0 & 255, x0, i1 > 3, None)", "s = st[k & 7]", "s = s[-4:] + st[i0 & 3]", "s = str(i1 & 1023)", "dd[k & 7] = i0 & 1023", "ds[st[k & 7]] = x0", "tt = (i1, x1)", "i0 = tt[0]",
                    "x1 = tt[1]", "i0 = abs(i0)", "i1 += max(i0, i2)", "x0 = math.sqrt(x0 * x0)", "vs.append(x0)", "ps.append(a)", "a = ps[-1]", "us = [i0, k]", "us = us[:3]", "i1 += len(s) + len(dd)", "x2 = x2 % 7.5",
                    "i2 = i2 ** 2 % 1000003", "zs = [k, x0, None, True]"]  # fmt: skip
            hard = ["i0 += dd[i1 & 15]", "x0 = ds[s]", "i0 = int(x0)", "i1 = int(s)", "s = s[i0 & 7]", "i2 += us[k]", "x0 = math.sqrt(x1)", "i2 = 1 << (i1 & 127)"]
            if r.random() < 0.4:
                self.line(depth, "try:")
                self.line(depth + 1, r.choice(hard))
                self.line(depth, "except (KeyError, ValueError, IndexError, OverflowError) as e:")
                self.line(depth + 1, r.choice(["i1 += len(str(e))", "x1 = 0.25", "s = 'none'"]))
            elif r.random() < 0.3:
                self.line(depth, r.choice(["if s == st[k & 7]:", "if s < 'c':", "if (k & 7) in dd:", "if s in ds:", "if 'b' in s:"]))
                self.line(depth + 1, r.choice(some))
            else:
                self.line(depth, r.choice([*some, r.choice(hard)]))
            return
        if self.calls and r.random() < 0.35:
            text = r.choice(["i0 = g{j}(i1, k, x1, a, p)", "x0 = f{j}(k, i2 & 1023, x1, a, q)", "i2 = a.m(i0 & 65535)", "a.set(k)", "x2 = a.h(x0)", "i1 += g{j}(k, 3, 0.5, ps[k & 3], None)"]).format(j=r.randrange(3))
            if r.random() < 0.4:
                self.line(depth, "try:")
                self.line(depth + 1, text)
                self.line(depth, "except ValueError as e:")
                self.line(depth + 1, r.choice(["i1 += len(str(e))", "x1 = 0.25", "k = 1"]))
            else:
                self.line(depth, text)
            return
        if self.objects and r.random() < 0.4:
            k = r.randrange(24)
            if k >= 16:
                if r.random() < 0.3:
                    self.line(depth, r.choice(["z = a.z", "z = zs[k & 3]"]))
                    self.line(depth, "if isinstance(z, int):")
                    self.line(depth + 1, r.choice(["i2 = z", "i1 += z"]))
                else:
                    some = ["ps[k & 3] = a", "ps[i0 & 3] = ps[k & 3]", "G = G + 1", "G = i0 & 63", "i1 += G", "H = a", "H = p", "p = H", "a.v = i1", "a.w = x1", "a.b = not a.b",
                            "a.next = p", "a.next = None", "a.o = None", "a.o = i1", "a.z = i0", "a.z = x0", "a.z = None", "zs[k & 3] = i0", "zs[k & 3] = x2", "zs.append(k)", "us.append(i0 & 255)", "vs.append(x0)",
                            "ts.append(a.b)", "cs.append(a)", "us[k & 1] = i2"]  # fmt: skip
                    self.line(depth, r.choice(some))
            elif k < 11:
                some = ["a = ps[k & 3]", "a = ps[i0 & 3]", "p = a.next", "p = a.next", "p = None", "p, q = q, p", "p = a", "q = p", "a.v = i0", "a.w = x0", "a.next = p"]
                self.line(depth, some[k] if k < 8 or r.random() < 0.4 else r.choice(some[:8]))
            elif k < 14:
                self.line(depth, r.choice(["if p is not None:", "while p is not None:"]))
                self.line(depth + 1, r.choice(["a = p", "i1 += p.v", "x1 += p.w", "i0 = p.v & 255"]))
                self.line(depth + 1, r.choice(["p = p.next", "p = None"]))
            else:
                self.line(depth, "o = a.o")
                self.line(depth, "if o is not None:")
                self.line(depth + 1, r.choice(["i2 += o", "i1 = o & 1023"]))
            return
        k = r.randrange(13)
        if k < 4:
            self.line(depth, f"i{r.randrange(3)} = {self.int_(2)}")
        elif k < 7:
            self.line(depth, f"x{r.randrange(3)} = {self.float_(2)}")
        elif k == 7:
            self.line(depth, r.choice(["i0, i1 = i1, i0", "x0, x1, x2 = x1, x2, x0", "i0, i1, i2 = i2, i0, i1", "x1 = x2", "i2 = i0"]))
        elif k == 8:
            self.line(depth, r.choice(["i0 = i0 % 1024", "i1 = i1 & 65535", "x0 = x0 * 0.5", "i2 = i2 % 1048576"]))
        elif k == 9 and left > 0 and self.loops < 3:
            self.loop(depth, left - 1)
        elif left > 0:
            self.line(depth, f"if {self.cond()}:")
            for _ in range(r.randint(1, 2)):
                self.statement(depth + 1, left - 1)
            if r.random() < 0.5:
                self.line(depth, "else:")
                self.statement(depth + 1, left - 1)
        else:
            self.line(depth, r.choice(["i0 += 1", "i1 -= k", "x2 += 0.25", "if i0 > 5: continue", "if x0 > 1e6: break"]))

    def loop(self, depth: int, left: int) -> None:
        r = self.r
        self.loops += 1
        if r.random() < 0.7:
            self.line(depth, f"for k in range({r.choice(['n', '7', '40, 0, -1', '3, n, 2'])}):")
        else:
            c = f"c{self.loops}"
            self.line(depth, f"{c} = 0")
            self.line(depth, f"while {c} < {r.choice(['n', '9'])}:")
            self.line(depth + 1, f"{c} += 1")
        for _ in range(r.randint(2, 5)):
            self.statement(depth + 1, left)

    def text(self) -> str:
        if self.dynamic:
            self.line(0, "# snakehead: mode=python")
            self.line(0, "def show(v):")
            self.line(1, "if isinstance(v, float):")
            self.line(2, "return repr(v)")
            self.line(1, "return v % 1000000007")
            self.line(0, "")
            self.line(0, "")
        if self.objects:
            self.out += ["from __future__ import annotations", "import math", "from typing import Any", ""]
            self.out += OBJECTS.strip("\n").split("\n") + ["", ""]
        if self.calls:
            for j in range(3):
                self.helper(j)
        self.line(0, "def f(n, i0, i1, i2, x0, x1, x2):" if self.dynamic else "def f(n: int, i0: int, i1: int, i2: int, x0: float, x1: float, x2: float) -> None:")
        if self.objects:
            self.line(1, "global G, H")
        self.line(1, "k = 0")
        at = 1
        if self.lists:
            for text in ("ns = [1, 2.5, 3, 2 ** 40, 5, -0.5, 7, 2 ** 46]" if self.dynamic else "ns = [1, -2, 3, 2 ** 70, 5, 6, 7, 2 ** 61]", "fs = [0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5]", "gs = [k * 0.25 for k in range(8)]", "bs = [k % 3 == 0 for k in range(8)]", "try:"):  # fmt: skip
                self.line(1, text)
            at = 2
        if self.objects:
            for text in ("ps = make()", "a = ps[1]", "p: P | None = ps[2]", "q: P | None = None", "zs: list[Any] = [1, 2.5, None, True]", "us = [1, 2]", "vs = [0.5]", "ts = [True]", "cs = [a]",
                         *(["st = list('abcdefgh')", "s = 'abcd'", "dd = {1: 2, 3: 4}", "ds = {'a': 0.5, 'c': 2.5}", "tt = (1, 0.5)"] if self.calls else [])):  # fmt: skip
                self.line(at, text)
        self.loop(at, 2)
        if self.r.random() < 0.5:
            self.loop(at, 2)
        if self.lists:
            self.line(1, "except (IndexError, TypeError, ZeroDivisionError, OverflowError) as e:" if self.dynamic else "except IndexError:")
            self.line(2, "print(type(e).__name__)" if self.dynamic else "print('index')")
            self.line(1, "print([show(n) for n in ns], fs, gs, bs)" if self.dynamic else "print([n % 1000003 for n in ns], fs, gs, bs)")
        if self.objects:
            self.line(at, "print([p is x for x in ps], q is None, [a is x for x in ps], [(x.v % 1000000007, x.w, x.next is None, x.o, said(x.z), x.b) for x in ps])")
            self.line(at, "print(G, H is a, [said(z) for z in zs[:20]], len(zs), us[:9], us[-1], len(us), vs[-1], len(vs), sum([1 for t in ts if t]), len(cs), cs[-1] is a, sum([c.v % 1009 for c in cs]))")
        if self.calls:
            self.line(at, "print(s, dd, ds, tt, us, len(ps))")
        self.line(1, "print(show(i0), show(i1), show(i2), i0 > 0, k, x0, x1, x2)" if self.dynamic else "print(i0 % 1000000007, i1 % 1000000007, i2 % 1000000007, i0 > 0, k, x0, x1, x2)")
        self.line(0, "")
        self.line(0, "")
        self.line(0, "def main() -> None:")
        if self.calls:
            self.line(1, "global G")
        for a in ("30, 1, 2, 3, 0.5, 1.5, -2.0", "50, 2 ** 61, -(2 ** 62), 7, 1e300, 0.0, -0.0", "12, 2 ** 90, 5, -1, float('nan'), float('inf'), 3.0", "0, 0, 0, 0, 0.0, 0.0, 0.0", "300, 3, 5, 9, 1.0, 2.0, 3.0", *(["40, 0.5, 3, 2.25, 4, 1, 2.0", "60, 7, 1.5, 2 ** 47 - 9, 1, 2, 3", "300, 3, 5, 9, 1.0, 2.0, 3.0"] if self.dynamic else [])):
            if self.calls:
                self.line(1, "try:")
                self.line(2, f"f({a})")
                self.line(1, "except (KeyError, IndexError, ValueError, OverflowError) as e:")
                self.line(2, "print(e)")
                self.line(1, "G = 0")
            else:
                self.line(1, f"f({a})")
        self.line(0, "")
        self.line(0, "")
        self.line(0, "main()")
        return "\n".join(self.out) + "\n"

# Slices, their copies and sums, `insert` and `pop`; sets; tuples of Anys
# (bounds on both sides of an end, of lists of each kind; the ones of this program that are wrong by one write before a list or give one of length -1)
SLICES_BOUNDS = '''
from __future__ import annotations


class P:
    def __init__(self, xs: list[str]) -> None:
        self.xs = xs


def up(p: P) -> P:
    return P(p.xs[:-1])


def put(xs: list[int], ys: list[int], a: int, b: int, c: int, d: int) -> None:
    xs[a:b] = ys[c:d]


def turned(xs: list[int], ys: list[int], a: int, b: int, c: int, d: int) -> None:
    xs[a:b] = ys[c:d:-1]


def cut(xs: list[int], a: int, b: int) -> list[int]:
    return xs[a:b]


def texts(xs: list[str], a: int, b: int) -> list[str]:
    return xs[a:b]


def main() -> None:
    q = P(["a", "b", "c", "d"])
    s = 0
    for i in range(300):
        p = up(q)
        s += len(p.xs) + len(up(up(p)).xs)
    print(s)
    xs = [1, 2, 3, 4, 5, 6, 7, 8]
    ts = [str(x) for x in xs]
    h = 0
    for a in range(-10, 11):
        for b in range(-10, 11):
            k = cut(xs, a, b)
            t = texts(ts, a, b)
            h = (h * 31 + sum(k) + len(k) * 7 + len(t) + len("".join(t)) + (int(t[0]) if t else 0)) % 1000003
    print(h)
    for a in range(-10, 11):
        for b in range(-10, 11):
            for c in range(-5, 6, 2):
                for d in [-5, -3, -1, 0, 2, 4]:
                    zs = [1, 2, 3, 4, 5, 6, 7, 8]
                    ys = [a + 20, b + 40, c + 60, d + 80]
                    put(zs, ys, a, b, c, d)
                    for z in zs:
                        h = (h * 31 + z) % 1000003
                    vs = [1, 2, 3, 4, 5, 6, 7, 8]
                    turned(vs, ys, a, b, c, d)
                    for z in vs:
                        h = (h * 31 + z) % 1000003
        print(a, h)


main()
'''
SLICES = '''
from __future__ import annotations


class P:
    def __init__(self, x: int) -> None:
        self.x = x


def turned(n: int, xs: list[int]) -> int:
    s = 0
    for i in range(n):
        k = i % (len(xs) + 2)
        xs[: k + 1] = xs[k::-1]
        s = (s * 3 + xs[0] - xs[-1] * 5) % 1000003
    return s


def rolled(n: int, xs: list[int]) -> int:
    s = 0
    for i in range(n):
        k = i % len(xs)
        xs[k:] = xs[k + 1 :] + xs[k : k + 1]
        s = (s * 7 + xs[k] + len(xs)) % 1000003
    return s


def parts(n: int, xs: list[int], fs: list[float], ps: list[P], big: int) -> int:
    s = 0
    for i in range(n):
        a, b = i % 23 - 11, i % 19 - 9
        ys = xs[a:b]
        zs = xs[a:]
        zs += ys
        us = xs[::2] if i & 1 else xs[b:a:-3]
        s += len(ys) * 3 + len(zs) * 5 + len(us) * 7 + sum(zs) + sum(us)
        gs = fs[a:b]
        qs = ps[b:a]
        for q in qs:
            s += q.x
        for g in gs:
            s += int(g * 2)
        if i % 97 == 0:
            s += len(xs[:big]) + len(xs[-big : big * 2])
    return s


def sizes(n: int, xs: list[int]) -> int:
    s = 0
    for i in range(n):
        if len(xs) > 40:
            xs[3:30] = xs[1:2]
        else:
            xs[i % 5 : i % 7] = xs[2:9]
        s = (s * 3 + len(xs) + xs[i % len(xs)]) % 1000003
    return s


def itself(n: int, xs: list[int]) -> int:
    s = 0
    for i in range(n):
        ys = xs[1:4]
        ys[0:1] = ys
        xs[0:3] = ys[0:3]
        s = (s + xs[0] * 3 + xs[1] + len(ys)) % 1000003
        xs[i % 6] = i
    return s


def moved(n: int, xs: list[int], big: int) -> int:
    s = 0
    for i in range(n):
        x = xs.pop(0)
        xs.insert(i % 11 - 3, x)
        y = xs.pop()
        xs.insert(-2, y)
        z = xs.pop(-3)
        xs.append(z)
        if i % 1001 == 7:
            xs.insert(2, big + i)
            s = (s + xs.pop(2)) % 1000003
        s = (s * 3 + xs[0] + xs[-1]) % 1000003
    return s


def objects(n: int, ps: list[P]) -> int:
    s = 0
    for i in range(n):
        p = ps.pop(i % 3)
        ps.insert(i % 5, P(p.x + 1) if i % 4 == 0 else p)
        ps[1:3] = ps[2:0:-1]
        s += ps[0].x
    return s


def spliced(n: int, xs: list[int], ys: list[int], fs: list[float], ps: list[P], big: int) -> int:
    s = 0
    for i in range(n):
        a, b, c = i % 13 - 6, i % 11 - 5, i % 7
        k = i % 9 + 1
        xs[:k] = ys[:k]
        xs[-k:] = ys[-k:]
        s = (s * 3 + sum(xs) * 7 + len(xs)) % 1000003
        ys[c:] = xs[c:]
        xs[:k] = xs[c : c + k]
        xs[c:] = xs[:c:-1]
        s = (s * 3 + sum(ys) + sum(xs) * 5 + len(xs)) % 1000003
        ys[:a] = xs[b::-1]
        xs[a:] = ys[:b]
        fs[:k] = fs[k - 1 :: -1]
        fs[a:b] = fs[b:]
        ps[: c + 1] = ps[c::-1]
        s = (s * 3 + sum(ys) + sum(xs) * 5 + int(sum(fs, 0.0) * 2) + ps[0].x * 11 + ps[-1].x) % 1000003
        if i % 100 == 99:
            xs[:big] = ys[-big:]
        if len(xs) < 4 or len(xs) > 20:
            xs[:] = [i + j for j in range(10)]
        if len(ys) < 4 or len(ys) > 20:
            ys[:] = [i * j for j in range(c + 6)]
        if len(fs) < 4 or len(fs) > 20:
            fs[:] = [j / 2 for j in range(c + 8)]
        s = (s * 3 + len(xs) + len(ys) * 3 + len(fs) * 5) % 1000003
    return s


def beyond(n: int, xs: list[int]) -> str:
    out = ""
    for i in range(n):
        try:
            if i % 50 == 49:
                out += str(xs.pop(i)) + ","
            elif i % 50 == 48:
                xs[::2] = xs[:1]
            elif i % 50 == 47:
                out += str(len(xs[:: i % 47]))
            elif i % 50 == 46:
                xs.insert(1 << 70, 5)
            else:
                xs[1:2] = xs[2:3]
        except (IndexError, ValueError, OverflowError) as e:
            out += str(e)[:12] + ";"
    return out


def garbage(n: int) -> int:
    kept: list[list[int]] = []
    s = 0
    for i in range(n):
        ys = [i, i + 1, i + 2, i + 3]
        kept.append(ys[1:3] + ys)
        if len(kept) > 5000:
            kept[:4000] = kept[4000:4100]
        s += len(kept[-1])
        zs = kept[i % len(kept)][:]
        zs.insert(1, zs.pop(0))
        s += zs[1]
    return s


def main() -> None:
    big = 1 << 70
    print(turned(5000, list(range(9))), rolled(5000, list(range(7))), rolled(300, list(range(40))))
    print(parts(3000, list(range(15)), [x / 2 for x in range(15)], [P(x) for x in range(15)], big))
    print(sizes(4000, list(range(12))), itself(3000, list(range(8))), moved(5000, list(range(12)), big))
    print(objects(4000, [P(x) for x in range(8)]), beyond(400, list(range(12))), garbage(20000))
    print(spliced(4000, list(range(10)), list(range(20, 30)), [x / 2 for x in range(10)], [P(x) for x in range(9)], big))
    print(turned(100, [big, 1, -big, 3]), moved(100, [big + i for i in range(9)], big) if big else 0)


main()
'''
SLICES_ANYS = '''
def sets(n, big):
    s = 0
    for i in range(n):
        a = set()
        for k in range(i % 13):
            a.add(k * 7 - 20)
            a.add(-1)
            a.add(-2)
            a.add("w" + str(k % 4))
        if i % 50 == 0:
            a.add(big)
            a.add(None)
            a.add((i, 1))
            a.add(1.0)
            a.add(True)
            a.add(1)
        s += len(a) * 3 + (5 in a) + ("w2" in a)
    return s


class Same:
    def __init__(self, x):
        self.x = x
        self.asked = 0

    def __hash__(self):
        return self.x

    def __eq__(self, o):
        self.asked += 1
        return isinstance(o, int) and o == self.x


def same(n):
    s = 0
    p = Same(5)
    for i in range(n):
        a = set()
        a.add(p)
        for k in range(8):
            a.add(k)
        s += len(a)
    return s, p.asked


def tuples(n, xs):
    s = 0
    for i in range(n):
        t = tuple([x + i for x in xs])
        for k in range(len(t)):
            s += t[k] - t[-1]
        u = (i, "a", 2.5)
        s += u[i % 2 * 2]
        try:
            s += t[i % 9]
        except IndexError:
            s += 1
    return s


def lists(n, xs, big):
    s = 0
    for i in range(n):
        xs.append(i)
        xs.append("a" if i % 7 == 0 else big if i % 11 == 0 else 1.5)
        x = xs.pop()
        y = xs.pop(0)
        xs.insert(i % 4, y)
        s += len(xs) + (0 if isinstance(x, str) else 1)
        if len(xs) > 30:
            xs[2:20] = xs[5:2:-1]
    return s, xs


def steps(n, m):
    s = 0
    for i in range(n):
        for k in range(m):
            s += k
        for k in range(i % 5, 40, 7):
            s += k * 3
        for k in range(10, i % 5, -3):
            s += k * 5
        for c in ["a", 1, 2.5, None]:
            s += 1 if c is None else 2
        for c in "xyz":
            s += len(c)
        for a, b in zip((1, 2, 3), [4, 5]):
            s += a * b
        for a, b in enumerate({"p": 1, "q": 2}):
            s += a + len(b)
    return s


def ends(n, r):
    s = 0
    for i in range(n):
        it = iter(r)
        for x in it:
            s += x
            if x == 5:
                break
        for x in it:
            s += x * 100
    return s


def changed(n):
    s = 0
    for i in range(n):
        xs = [1, 2, 3]
        for x in xs:
            s += x
            if len(xs) < 9:
                xs.append(x + 1)
    return s


class Lists:
    def __init__(self):
        self.got = []

    def add(self, x):
        self.got.append(x)

    def pop(self, i=0):
        return self.got[i]


def own(n, some):
    s = 0
    for i in range(n):
        for o in some:
            o.add(i % 9)
            s += 1
    return s, len(some[0].got), len(some[1])


def main():
    big = 1 << 70
    print(sets(900, big), same(300), tuples(800, [1, 2, 3, 4]), tuples(300, [1.5, 2]))
    print(lists(3000, [], big), steps(500, 6), ends(400, range(9)), ends(400, [5, 1, 5]), changed(500))
    print(own(1000, [Lists(), set()]))


main()
'''


# Generators: what they hold from yield to yield, their ends, what raises in them, and who takes their values
GENERATORS = '''
from __future__ import annotations

from typing import Generator, Iterator


class P:
    def __init__(self, x: int) -> None:
        self.x = x


class Tree:
    def __init__(self, left: Tree | None, v: int, right: Tree | None) -> None:
        self.left = left
        self.v = v
        self.right = right

    def __iter__(self) -> Iterator[int]:
        if self.left is not None:
            for x in self.left:
                yield x
        yield self.v
        if self.right is not None:
            for x in self.right:
                yield x


def tree(lo: int, hi: int) -> Tree | None:
    if lo >= hi:
        return None
    m = (lo + hi) // 2
    return Tree(tree(lo, m), m, tree(m + 1, hi))


def count(n: int, big: int) -> Iterator[int]:
    i = 0
    s = big
    while i < n:
        yield i
        i += 1
        if i % 40 == 0:
            yield s
            s += 1


def halves(xs: list[float]) -> Iterator[float]:
    s = 0.0
    for x in xs:
        s += x
        yield s / 2
    yield -s


def flags(n: int) -> Iterator[bool]:
    b = False
    for i in range(n):
        b = not b
        yield b
        yield i % 3 == 0


def objects(n: int) -> Iterator[P]:
    last = P(0)
    kept = [last]
    for i in range(n):
        yield last
        last = P(last.x + i)
        kept.append(last)
        if len(kept) > 7:
            kept.pop(0)
        yield kept[0]


def pairs(xs: list[int]) -> Iterator[tuple[int, str]]:
    for x in xs:
        if x % 2:
            yield x, "o" + str(x)
        else:
            yield x, "e"


def raising(n: int) -> Iterator[int]:
    for i in range(n):
        if i == 13:
            raise ValueError("at " + str(i))
        yield 100 // (17 - i)


def six(a: int) -> int:
    b, c, d, e = a + 1, a + 2, a + 3, a + 4
    return b * c - d * e + a


def guarded(n: int, log: list[str]) -> Iterator[int]:
    try:
        for i in range(n):
            yield i + six(i) * 0
    finally:
        log.append("closed " + str(n))


def averages() -> Generator[float, float, str]:
    s = 0.0
    n = 0
    x = yield 0.0
    while x >= 0:
        s += x
        n += 1
        x = yield s / n
    return "end " + str(n)


def through(n: int) -> Iterator[int]:
    for x in count(n, 7):
        if x % 3 != 1:
            yield x * 2


def wide(a: int, b: int, c: float, s: str) -> Iterator[int]:
    d, e, f, g = a + 1, b + 2, c + 3, s + "z"
    while a < 30:
        a += 1
        yield a
        b += d
        yield b + e
        c += f
        yield int(c)
        s = g if a % 2 else s + "y"
        yield len(s)


def total(n: int, big: int) -> int:
    s = 0
    for k in range(n):
        for x in count(k % 90, big):
            s += x
            if x == 77:
                break
        for y in through(k % 50):
            s += y
    return s


def many(n: int) -> str:
    out = 0.0
    m = 0
    log: list[str] = []
    for k in range(n):
        for h in halves([0.5, k, 2.25]):
            out += h
        for b in flags(k % 5):
            m += 1 if b else 3
        for p in objects(k % 12):
            m += p.x
        for a, t in pairs([k, 3, 4]):
            m += a + len(t)
        for w in wide(k % 40, 3, 1.5, "q"):
            m += w
        try:
            for r in raising(k % 20):
                m += r
        except (ValueError, ZeroDivisionError) as e:
            m += len(str(e))
        for z in guarded(k % 4, log):
            m += z
            if z == 2:
                break
    return str(out) + " " + str(m) + " " + str(len(log)) + log[-1] + str(sum(len(x) for x in log))


def sent(n: int) -> str:
    out = ""
    for k in range(n):
        g = averages()
        next(g)
        s = 0.0
        for i in range(k % 9):
            s += g.send(i * 1.5)
        try:
            g.send(-1.0)
        except StopIteration:
            out = str(s) + " " + str(k)
    return out


def taken(n: int, big: int) -> int:
    s = 0
    for k in range(n):
        s += sum(count(k % 60, big)) + len(list(through(k % 30))) + max(count(5, 9)) + len([x for x in count(k % 9, 1) if x % 2])
        s += sum(x * x for x in count(k % 7, 3))
        g = count(6, 0)
        s += next(g) + next(g)
        for x in g:
            s += x
            for y in g:
                s += y * 10
                break
        s += next(g, 1000)
    return s


def main() -> None:
    big = 1 << 80
    t = tree(0, 60)
    s = 0
    if t is not None:
        for k in range(20):
            for v in t:
                s = (s * 3 + v) % 1000003
    print(s, total(200, big), many(120))
    print(sent(100), taken(150, big))


main()
'''
GENERATORS_ANYS = '''
def count(n):
    i = 0
    while i < n:
        yield i
        i += 1


def mixed(n, xs):
    last = None
    for i in range(n):
        yield i
        yield last
        last = i * 0.5 if i % 2 else "s" + str(i % 3)
        for x in xs:
            yield x
    return last


def permutations(xs):
    pool = tuple(xs)
    n = len(pool)
    at = list(range(n))
    cycles = list(range(1, n + 1))[::-1]
    yield tuple(pool[i] for i in at)
    while n:
        for i in reversed(range(n)):
            cycles[i] -= 1
            if cycles[i] == 0:
                at[i:] = at[i + 1:] + at[i:i + 1]
                cycles[i] = n - i
            else:
                j = cycles[i]
                at[i], at[-j] = at[-j], at[i]
                yield tuple(pool[i] for i in at)
                break
        else:
            return


def nested(d):
    if d == 0:
        yield 1
        return
    yield d
    yield from nested(d - 1)
    for x in nested(d - 1):
        yield x + 1


def wrong(n):
    for i in range(n):
        yield 10 // (5 - i)


class Bag:
    def __init__(self, xs):
        self.xs = xs

    def __iter__(self):
        for x in self.xs:
            yield x

    def doubled(self, by=2):
        for x in self:
            yield x * by


class Steps:
    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


def itself():
    yield 1
    try:
        for x in running[0]:
            yield x
    except ValueError as e:
        yield str(e)


running = []


def total(n):
    s = 0
    t = 0
    for k in range(n):
        for x in count(k % 30):
            s += x
        for x in mixed(k % 6, [1, 2.5, None]):
            t += 1 if x is None else len(x) if isinstance(x, str) else x
        for x in Bag([1, 2, k]).doubled():
            s += x
        for x in Bag("ab").doubled(k % 3):
            s += len(x)
        for x in Steps(k % 5):
            s += x
        for x in nested(k % 6):
            s += x
        try:
            for x in wrong(k % 9):
                s += x
        except ZeroDivisionError as e:
            s += len(str(e))
        g = count(4)
        s += sum(g) + sum(g)
        s += len(set(x % 3 for x in count(k % 20))) + max(count(3))
    return s, t


def down(k):
    if k:
        for x in down(k - 1):
            yield x
    yield k


def deep(n):
    return sum(down(n))


def main():
    print(total(150))
    n = 0
    for k in range(3):
        for p in permutations(range(5)):
            if len(set(p[i] + i for i in range(5))) == 5 == len(set(p[i] - i for i in range(5))):
                n += 1
    print(n, sum(1 for p in permutations("abcd")), deep(50), deep(200))
    g = itself()
    running.append(g)
    print(list(g))
    try:
        print(deep(100000))
    except RecursionError:
        print("deep")


main()
'''


# Calls that tell a few classes apart, whose methods go in (inline.py, cases): they raise, call each other and themselves, give objects of
# several types, and are left at every depth; `and` and `or` of fields (either.py)
CASES = '''
from __future__ import annotations

import traceback


class Rec:
    def __init__(self, n: int) -> None:
        self.n = n
        self.on = n % 2 == 0
        self.next: Rec | None = None


class State:
    def __init__(self, k: int) -> None:
        self.k = k
        self.a = k % 2 == 0
        self.b = k % 3 == 0
        self.c = k % 5 == 0
        self.rec: Rec | None = None

    def held(self) -> bool:
        return self.c or (not self.a and self.b)

    def three(self) -> bool:
        return self.a and self.b and not self.c

    def mixed(self) -> bool:
        return (self.a or self.b) and (self.b or self.c)

    def flip(self) -> State:
        self.a, self.b, self.c = self.b, self.c, not self.a
        return self


class Task(State):
    def __init__(self, k: int, log: list[int]) -> None:
        super().__init__(k)
        self.log = log
        self.link: Task | None = None

    def fn(self, x: int, r: Rec | None) -> Task | None:
        raise NotImplementedError

    def weight(self, x: int) -> float:
        raise NotImplementedError

    def run(self, x: int) -> Task | None:
        if self.three():
            self.flip()
            r = self.rec
        else:
            r = None
        return self.fn(x, r)

    def other(self) -> Task | None:
        return self.link


class One(Task):
    def fn(self, x: int, r: Rec | None) -> Task | None:
        if r is None:
            self.rec = Rec(x)
            return self.link
        if x % 11 == 10:
            raise ValueError("one " + str(x))
        r.n += x
        return self.pick(r.n)

    def pick(self, i: int) -> Task:
        t = self.link
        if t is None or i % 4 == 3:
            return self
        return t

    def weight(self, x: int) -> float:
        return x * 0.5


class Two(Task):
    def fn(self, x: int, r: Rec | None) -> Task | None:
        if x > 3 and self.link is not None:
            return self.link.fn(x - 3, r)
        self.log.append(x)
        return self

    def weight(self, x: int) -> float:
        if x <= 0:
            return 1.0
        return self.weight(x - 1) + 0.25


class Three(Task):
    def fn(self, x: int, r: Rec | None) -> Task | None:
        for i in range(x % 5):
            self.k += i
        if self.k % 7 == 6:
            return None
        return self.flip_all(x)

    def flip_all(self, x: int) -> Task:
        self.flip()
        return self if self.held() else One(x, self.log)

    def weight(self, x: int) -> float:
        return 100.0 / (x % 4)


class Four(Three):
    def weight(self, x: int) -> float:
        t = self.link
        return 0.0 if t is None else t.weight(x + 1) * 2


def ring(log: list[int]) -> list[Task]:
    all: list[Task] = [One(1, log), Two(2, log), Three(3, log), Four(4, log), One(6, log), Two(30, log)]
    for i in range(len(all)):
        all[i].link = all[(i + 1) % len(all)]
    return all


def schedule(all: list[Task], n: int) -> int:
    t: Task | None = all[0]
    s = 0
    for i in range(n):
        if t is None:
            t = all[i % len(all)]
            s += 1000
        if t.held():
            t.flip()
            t = t.other()
        else:
            t = t.run(i)
        s += 1 if t is not None and t.mixed() else 2
    return s


def tried(all: list[Task], n: int) -> str:
    out = ""
    k = 0
    while k < n:
        try:
            k += 7
            out += str(schedule(all, k)) + ","
        except ValueError as e:
            out += str(e) + ";"
    return out


def weights(all: list[Task], n: int) -> float:
    s = 0.0
    for i in range(n):
        t = all[i % len(all)]
        try:
            s += t.weight(i % 9)
        except ZeroDivisionError:
            s -= 1.0
    return s


def nested(t: Task, x: int, d: int) -> int:
    r = t.fn(x, t.rec)
    if d == 0 or r is None:
        return t.k
    return nested(r, x + 1, d - 1) + (1 if t.held() else 0)


def bare(t: Task) -> None:
    t.fn(1, None)


def main() -> None:
    log: list[int] = []
    all = ring(log)
    for n in (5, 40, 300):
        print(tried(all, n), weights(all, n), len(log), sum(log), [t.k for t in all])
    for t in all:
        for x in range(12):
            try:
                print(nested(t, x, 9), end=" ")
            except ValueError as e:
                print(e, end=" ")
    print()
    for i in range(300):
        for t in all:
            if not isinstance(t, Three):
                t.weight(i % 4 + 1)
    try:
        for i in range(400):
            bare(all[i % 2] if i < 390 else Task(1, log))
    except NotImplementedError:
        print(traceback.format_exc())
    try:
        for i in range(400):
            all[0].rec = Rec(1)
            all[0].fn(i % 9 if i < 390 else 10, all[0].rec)
    except ValueError:
        print(traceback.format_exc())


main()
'''


# Loops over ranges, lists and iterators that are values of no known type; the few classes without hints
CASES_ANYS = '''
R = range(4)
DOWN = range(9, 0, -2)
NONE = range(3, 3)
XS = [1, 2.5, "x", None]
FAR = range(2 ** 60, 2 ** 60 + 3)


class Base:
    def __init__(self, x):
        self.x = x
        self.up = None

    def go(self, y):
        raise NotImplementedError

    def twice(self, y):
        return self.go(y), self.go(y)


class A(Base):
    def go(self, y):
        for i in R:
            self.x += i
        return self.x if y else None


class B(Base):
    def go(self, y):
        if self.up is not None and self.up.x > 5 or not y:
            return self.up
        return self


class C(A):
    def go(self, y):
        s = 0
        for i in y:
            s = i
        return s


def loops(n):
    s = 0
    for k in range(n):
        for i in R:
            s += i
            if i == 2 and k % 3 == 0:
                break
        for i in DOWN:
            s += i * k
        for i in NONE:
            s += 1000
        for x in XS:
            if x is None:
                s += 1
            elif not isinstance(x, str):
                s += int(x)
        for i in FAR:
            s ^= i
        for i in R:
            for j in R:
                s += i * j
        it = iter(R)
        next(it)
        for i in it:
            s += i
        for i in it:
            s += 1000000
        for i in (R if k % 2 else XS[:2]):
            s += int(i)
    return s


def grows(xs, n):
    for i in xs:
        if len(xs) < n:
            xs.append(i + 1)
    return len(xs), sum(xs)


def calls(all, n):
    s = 0
    for i in range(n):
        o = all[i % len(all)]
        r = o.go(R if type(o) is C else i % 3)
        s += r if isinstance(r, int) else 7 if r is None else r.x
        if i % 50 == 49:
            p, q = all[1].twice(i % 2)
            s += (p is q) + (p is None)
    return s


def wrong(n, last):
    s = 0
    for i in range(n):
        try:
            for x in (R if i < n - 3 else last):
                s += 1
        except TypeError as e:
            s += len(str(e))
    return s


def mark(x):
    return x


def is_mark(o):
    if o is not None and o is not mark:
        return 0
    return 1 if o is mark else 2


def marks(n):
    s = 0
    for i in range(n):
        s = s * 3 % 1000003 + is_mark([mark, None, A, 5][i % 4])
    return s


def kept(n):
    out = []
    for i in range(n):
        it = iter(R)
        for x in it:
            if x == i % 4:
                break
        if i % 9 == 0:
            out.append(it)
    return [list(it) for it in out[:5]], len(out)


def main():
    print(loops(3), loops(120))
    print(grows([1], 400), grows([5, 6], 30))
    a, b, c = A(1), B(2), C(3)
    b.up = a
    print(calls([a, b, c], 400), a.x, b.x, c.x)
    b.up = None
    print(calls([b, a], 200))
    b.go = lambda y: 5
    print(calls([a, b, c], 200))
    print(wrong(200, 5), wrong(200, None), wrong(200, "abc"))
    print(kept(300), marks(300))


main()
'''


# Methods that dynamic code calls by their names, whose bodies go in for the classes that have one (inline.py, by_name): what they give is made
# an Any; an object or a class that gets another method, a property or a default is not one of these
CASES_NAMED = '''
import traceback


class Node:
    def __init__(self, v, on):
        self.v = v
        self.on = on
        self.mark = 0
        self.other = None

    def out(self):
        return self.other

    def ready(self):
        return self.on

    def count(self):
        return self.v

    def half(self):
        return self.v * 0.5

    def quiet(self, m):
        self.mark = m

    def add(self, x):
        return self.v + x

    def far(self, n):
        return self.v if n <= 0 else self.other.far(n - 1)

    def check(self, m):
        if m % 13 == 12:
            raise ValueError("node " + str(m))
        return self.mark == m


class Pair(Node):
    def __init__(self, v, a, b):
        super().__init__(v, True)
        self.a = a
        self.b = b

    def out(self):
        if self.on:
            return self.a
        return self.b

    def ready(self):
        self.on = not self.on
        return self.out().ready()

    def count(self):
        return self.a.count() + 1

    def add(self, x):
        self.a.quiet(x)
        return self.a.add(x)

    def check(self, m):
        return self.b.check(m) or self.v / (m % 17)


# not told by its methods: a property, a default, a static one, a class's
class Odd:
    v = 4

    @property
    def out(self):
        return lambda: None

    def ready(self, m=3):
        return m

    @staticmethod
    def count():
        return 11

    @classmethod
    def half(cls):
        return cls.v


# an object that gets a method of its own from some time on
class Late:
    def value(self):
        return 1


class Later(Late):
    pass


def ring(n):
    all = [Node(i, i % 3 == 0) for i in range(n)]
    for i in range(n):
        all[i].other = all[(i + 1) % n]
    return all


def walk(xs, n):
    s = 0
    t = 0
    for i in range(n):
        x = xs[i % len(xs)]
        o = x.out()
        if o is not None:
            s += o.v
        if x.ready():
            s += x.count()
        t += x.half()
    return s, t


def changes(xs, n):
    s = 0
    for i in range(n):
        x = xs[i % len(xs)]
        x.quiet(i % 7)
        s += x.add(i) + x.mark
        if x.quiet(i) is None:
            s += 1
        s += x.far(i % 9)
    return s


def wrong(xs, n, args):
    out = []
    for i in range(n):
        x = xs[i % len(xs)]
        try:
            x.quiet(args[i % len(args)])
            r = x.add(args[(i // 3) % len(args)])
            out.append(r)
        except (TypeError, AttributeError) as e:
            out.append(type(e).__name__)
    return out[:20], len(out), [x.mark for x in xs[:5]]


def tried(xs, n):
    s = 0
    for i in range(n):
        try:
            if xs[i % len(xs)].check(i):
                s += 1
        except ValueError as e:
            s += len(str(e))
        except ZeroDivisionError:
            s += 100
    return s


def many(xs, n):
    s = 0
    for i in range(n):
        x = xs[i % len(xs)]
        s += x.count() * 2
        x.v += 1
    return s


def values(xs, n):
    s = 0
    for i in range(n):
        s += xs[i % len(xs)].value()
    return s


def bare(x, m):
    return x.check(m)


def main():
    all = ring(7)
    pairs = [Pair(i, all[i], all[i + 1]) for i in range(5)]
    both = all + pairs
    print(walk(all, 200), walk(pairs, 200), walk(both, 400))
    print(changes(all, 300), changes(all + pairs[:0], 100), tried(both, 500))
    print(wrong(all, 60, [1, 2.5, 3]), wrong(all, 60, [1, "x", None, 2 ** 80]))
    print(many(all, 300), [x.v for x in all])
    odd = Odd()
    print(odd.out(), odd.ready(), odd.count(), odd.half())
    s = 0
    for i in range(300):
        s += [all[0], odd][i % 2].count()
    print(s)
    for x in all:
        x.v = 2 ** 61 + x.v
    print(many(all, 100), all[0].half())
    for x in all:
        x.v = 3
    pairs[2].ready = lambda: "own"
    print([x.ready() for x in pairs], walk(both, 300))
    pairs[1].count = lambda: 1000
    print(many(pairs, 60), many(both, 200))
    late = [Late(), Later(), Late()]
    print(values(late, 200))
    late[0].value = lambda: 1000
    print(values(late, 200))
    for k in range(3):
        try:
            for i in range(200):
                bare(both[i % 12 if k else 0], 12 if i == 199 else i % 12)
        except (ValueError, ZeroDivisionError):
            print(traceback.format_exc())


main()
'''


# Tuples that are made Anys and tuples again, `isinstance`, powers, roots, int(), ints of 32 bits (in random), len and methods of the VM's own
ENTRIES = '''
from __future__ import annotations

from collections.abc import Iterator


class Box:
    def __init__(self, v: int) -> None:
        self.v = v
        self.text = ""
        self.all: list[str] = []


def by_str(d: dict[str, int], n: int) -> int:
    s = 0
    for i in range(n):
        for k in d:
            s += d[k] + len(k)
        for k, v in d.items():
            s += v * i
            if v == 5:
                continue
            s ^= len(k)
        for v in d.values():
            if v > 90:
                break
            s += v
    return s


def by_int(d: dict[int, float], n: int) -> float:
    s = 0.0
    for i in range(n):
        for k, v in d.items():
            s += k * v
        for k in d.keys():
            s -= k
    return s


def objects(d: dict[str, Box], n: int) -> int:
    s = 0
    for i in range(n):
        for k, b in d.items():
            b.v += i
            s += b.v
            if i == 7:
                b.text = k
        for b in d.values():
            s ^= b.v
    return s


def pairs(d: dict[tuple[int, str], list[int]], n: int) -> int:
    s = 0
    for i in range(n):
        for (a, t), xs in d.items():
            s += a * len(t) + xs[0]
            xs[0] = i
    return s


def grown(d: dict[int, int], at: int) -> int:
    s = 0
    try:
        for k in d:
            s += k
            if k == at:
                d[1000 + at] = 1
    except RuntimeError as e:
        print(e, s)
    return s


def replaced(d: dict[int, int], at: int) -> int:
    s = 0
    try:
        for k in d:
            s += k
            if k >= at:
                del d[k]
                d[k + 100] = k
            if s > 100000:
                break
    except RuntimeError as e:
        print(e, s)
    return s


def nested(d: dict[str, dict[str, int]], n: int) -> int:
    s = 0
    for i in range(n):
        for k, inner in d.items():
            for j, v in inner.items():
                s += v + len(k) * len(j)
    return s


def joined(n: int, piece: str) -> str:
    s = ""
    for i in range(n):
        s += piece
        if i % 7 == 3:
            s += "," + piece
    return s


def held(b: Box, n: int) -> str:
    s = "x"
    for i in range(n):
        s += "ab"
        if i % 5 == 2:
            b.text = s
        if i % 11 == 4:
            b.all.append(s)
        s += str(i)
    return s


def looked_at(n: int) -> int:
    s = ""
    t = ""
    total = 0
    for i in range(n):
        s += chr(97 + i % 26)
        total += len(s)
        if s == t or s[i % len(s)] == "c":
            total += 3
        if len(s) > 50:
            t = s
            s = ""
        s += s[:2]
    return total + len(t)


def twice(s: str, n: int) -> str:
    for i in range(n):
        if len(s) < 3000:
            s += s
        else:
            s = s[:5]
    return s


def wide(n: int) -> str:
    s = ""
    for i in range(n):
        s += "\\u00e9" if i % 3 else "\\U0001f600"
    return s


def collected(n: int) -> int:  # (the str before one that grew is free when the collector comes by, in a loop and in a generator)
    s = ""
    some: list[list[int]] = []
    for i in range(n):
        s += "abcdefgh"
        some = [[i] * 100]
    return len(s) + len(some)


def texts(n: int) -> Iterator[int]:
    s = ""
    some: list[list[int]] = []
    for i in range(n):
        for k in range(9):
            s += "abcdefgh"
            some = [[i] * 100]
        yield len(s) + len(some)


def main() -> None:
    print(collected(3500), sum(texts(300)))
    small = {"a": 1, "bb": 5, "ccc": 7}
    large = {str(i): i for i in range(120)}
    boxes = {c: Box(ord(c)) for c in "pqrs"}
    for n in (1, 3, 40):
        print(by_str(small, n), by_str(large, n), by_str({}, n), by_int({1: 0.5, 2**70: 2.0, -3: 1.5}, n), objects(boxes, n))
        print(pairs({(1, "x"): [4], (2, "yy"): [5]}, n), nested({"k": small, "l": large, "m": {}}, n))
        del large[str(n)]
        large["new" + str(n)] = n
        b = Box(1)
        print(joined(n, "q"), held(b, n), b.text, b.all, looked_at(n * 9), len(twice("abc", n)), wide(n), joined(n, ""))
    print([b.text for b in boxes.values()])
    for at in (0, 5, 29, 31):
        print(grown({i: i for i in range(30)}, at), replaced({i: i for i in range(30)}, at))


main()
'''

ENTRIES_ANYS = '''
def add(d, n):
    s = 0
    for i in range(n):
        for k in d:
            s += len(k)
        for k, v in d.items():
            s += v
        for v in d.values():
            s -= v * i
    return s


def mixed(d, n):
    out = []
    for i in range(n):
        for k, v in d.items():
            if isinstance(v, str):
                out.append(v)
            elif v is None:
                out.append(k)
            else:
                out.append(v + 1)
    return out


def changed(d, at):
    s = 0
    try:
        for i, k in enumerate(d):
            s += 1
            if i == at:
                d["more"] = 1
    except RuntimeError as e:
        print(e, s)
    try:
        for k, v in d.items():
            if v == at:
                d.pop(k)
    except RuntimeError as e:
        print(e)
    return s


def text(xs, n):
    s = ""
    for i in range(n):
        for x in xs:
            s += x
            if len(s) > 400:
                s = s[3:9]
        s += str(i)
    return s


def kept(n):
    s = "a"
    out = []
    for i in range(n):
        s += "b"
        if i % 4 == 1:
            out.append(s)
        s += "c"
    return s, out


def main():
    for n in (1, 2, 30):
        print(add({"a": 1, "bcd": 2}, n), add({"a": 1.5, "b": 2}, n), add({"a": 2**80, "b": 1}, n), add({}, n))
        print(mixed({1: "s", "t": None, 2.5: 3, (1, 2): 4.5, None: True}, n))
        print(text(["x", "yz", "\\u20ac"], n), kept(n))
    for at in (0, 1, 2, 9):
        print(changed({"a": 0, "b": 1, "c": 2}, at))


main()
'''

MIXED_ANYS = '''
import math
import random


class A:
    def __init__(self, x):
        self.x = x


class B(A):
    pass


class C(B):
    pass


class D:
    x = 3


class Xs(list):
    pass


def place(i):
    return i, i % 3


def named(i):
    return "n" + str(i), i * 0.5, A(i)


def held(n, given=None):
    s = 0
    for i in range(n):
        at = given
        if at is None:
            at = place(i)
        s += at[0] * 2 + at[1]
        who = None
        if i % 3:
            who = named(i)
        if who is not None:
            s += len(who[0]) + who[1] + who[2].x
        if i % 101 == 5:
            kept = [at, who]
            s += len(kept) + (kept[0] == (i, i % 3)) + (kept[1] is None)
    return s


def out(i, at=None):
    if at is None:
        at = place(i)
    if i % 7 == 0:
        return at
    return at[1], at[0]


def shown(n):
    s = ""
    for i in range(n):
        t = out(i)
        if i % 50 == 0:
            s += str(t) + str(out(i, (1.5, "a")))
    return s


def whats(n):
    all = [A(1), B(2), C(3), D(), None, 3, "x", 2.5, [1], (1, 2)]
    s = 0
    for i in range(n):
        o = all[i % len(all)]
        if isinstance(o, B):
            s += 1
        elif isinstance(o, A):
            s += 10
        elif isinstance(o, (D, int)):
            s += 100
        elif isinstance(o, str) or o is None:
            s += 1000
        if isinstance(o, C):
            s += 5
    return s


def powers(n):
    s = 0.0
    z = 0
    for i in range(n):
        x = i * 0.25 - 3
        s += x ** 2 + abs(x) ** 0.5 + z ** 2 + (x + 100) ** -1.5
        s += math.sqrt(abs(x)) + int(x * 7) + int(1e17 + i)
        if i % 40 == 0:
            z = z * 0.5 if z else i
    return s


def wrong(n):
    s = ""
    for i in range(n):
        x = 20.0 - i
        try:
            s += str(int(math.sqrt(x)))
            s += str(int((x - 19) ** -1))
            s += str(int(x * 1e300) > 0)
            s += str(int((x * 1e200) ** 2 * 0))
        except (ValueError, ZeroDivisionError, OverflowError) as e:
            s += type(e).__name__[0]
    return s


def words(n):
    random.seed(7)
    s = 0
    for i in range(n):
        s ^= random.getrandbits(i % 40 + 1)
        s += random.randrange(i + 1) + random.randrange(1 << 20)
        s += (i * 12345).bit_length() + (-i).bit_length() + (1 << i % 90).bit_length()
    return s


def many(n):
    s = 0
    own = Xs()
    some = [A(k) for k in range(5)]
    for i in range(n):
        own.append(i)
        for o in ["ab", [1, 2, 3], (1,), {1: 2}, {4, 5}, own]:
            s += len(o)
        if len(own) > 9:
            own.pop(0)
            own.remove(own[2])
        a = some[i % 5]
        some.remove(a)
        some.append(a)
        s += some[0].x
        try:
            if i % 90 == 3:
                some.remove(own)
        except ValueError as e:
            s += len(str(e))
        xs = [1, "a", None, 2.5, a]
        xs.remove(xs[i % 5])
        s += len(xs)
    return s


def items(n):
    kinds = [(1, "b", 2.5, None), [4, 5, 6], (7,), ("x", (8, 9), [10])]
    at = [0, 1, 2, -1, 3, True, 1 << 50, -(1 << 70), 0.0]
    s = ""
    for i in range(n):
        xs = kinds[i % 4]
        k = at[i % 7 if i % 31 else i % 9]
        try:
            s += str(xs[k])
        except (IndexError, TypeError) as e:
            s += type(e).__name__[0]
    return s


def sizes(n):
    some = [{1, 2}, (1, 2, 3), set(), (), [1], {1: 2, 3: 4}, "four", frozenset([1, 2, 3]), range(9), b"ab"]
    s = 0
    for i in range(n):
        s = s * 3 % 1000003 + len(some[i % len(some)])
        one = set()
        for k in range(i % 12):
            one.add(some[1][k % 3] + k * (i % 3))
        s += len(one) + len(tuple(x for x in one)) + sum(tuple([k * i for k in range(i % 7)]))
        if i % 60 == 7:
            some[2] = one
    return s


def backwards(n):
    s = 0
    for i in range(n):
        for k in reversed(range(i % 6)):
            s = s * 2 % 1000003 + k
        for k in reversed(range(i % 5 - 2, i % 3)):
            s = s * 2 % 1000003 + k
        for k in reversed(range(2 ** 62 - 3 + i % 2, 2 ** 62 - i % 3)):
            s += k % 1000
        for k in reversed(range(-(2 ** 62), -(2 ** 62) + i % 3)):
            s += k % 1000
        for k in reversed(range(9, i % 9, -2)):
            s += k
    return s


def main():
    print(held(600), held(300, (4, 5)), shown(300), whats(800), powers(500), wrong(60))
    print(words(600), many(700))
    print(items(400), sizes(500), backwards(300))


main()
'''


class Runner:
    def __init__(self, shvm: str, snakehead: str, more: str) -> None:
        self.more = more
        self.lists = False
        self.dynamic = False
        self.objects = False
        self.calls = False
        self.patience = 5.0
        self.shvm = shvm
        self.snakehead = snakehead

    def image(self, src: Path, *more: str) -> Path | None:
        out = src.with_suffix(".shbc")
        r = subprocess.run([self.snakehead, "build", "--vm", *more, str(src), "-o", str(out)], capture_output=True, cwd=src.parent)
        return out if r.returncode == 0 else None

    def run(self, image: Path, jit: str, mir: str, cwd: Path) -> tuple[int, str, str, tuple[int, ...]]:
        env = dict(os.environ, SNAKEHEAD_VM_JIT=jit, SNAKEHEAD_HASH_SEED="0")  # (the order of a set of strs is the same in each run)
        if mir != "":
            # (each answer of the compiler's is waited for, so that two runs are the same, but where the thread is what is tested)
            env["SNAKEHEAD_VM_MIR"] = mir + ("" if "late=" in mir else ",wait") + self.more + ",stats"
        try:
            r = subprocess.run([self.shvm, str(image)], capture_output=True, env=env, timeout=self.patience, cwd=cwd, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return -999, "", "", (0, 0, 0, 0)
        # (the statistics go where the program's errors do: to its output after sys.stderr = sys.stdout)
        out, err = r.stdout.decode(errors="replace"), r.stderr.decode(errors="replace")
        m = STATS.search(err) or STATS.search(out)
        # (how long something took, as a program of the corpus says it, is another number each time, or by chance the same twice)
        return r.returncode, STATS.sub("", out), TOOK.sub("", STATS.sub("", err)), tuple(map(int, m.groups())) if m else (0, 0, 0, 0)


def one_program(t: Runner, d: Path, name: str, text: str, *more: str) -> int:
    src = d / f"{name}.py"
    src.write_text(text)
    image = t.image(src, *more)
    assert image is not None
    want = t.run(image, "off", "", d)
    modes = [f"1,fail={k},every={e},regs={g}" for k in range(-2, 10) for e in (1, 2, 8, 64) for g in (100, 3, 1)] + ["1", "50", "1,throws=1", "1,throws=20", "1,throws=3,regs=3"]
    # (the compiler on its thread while the program runs; answers that come late, or are dropped. A short program may end before the first)
    modes += [f"{after},late={n}{more}" for after in (1, 50) for n in (0, 1, 5) for more in ("", ",fail=-2,every=8")]
    bad = 0
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for mode, got in zip(modes, ex.map(lambda m: t.run(image, "1", m, d), modes)):
            if got[:3] != want[:3] or got[3][0] == 0 and "late=" not in mode:
                bad += 1
                print("differs:", mode, got)
    print(f"{name}: {len(modes)} ways, {bad} differ")
    return bad


OPERATED = '''
import math


class V:
    def __init__(self, x=0, y=0):
        self.x = x
        self.y = y

    def __add__(self, o):
        if not isinstance(o, V):
            return NotImplemented
        return V(self.x + o.x, self.y + o.y)

    def __sub__(self, o):
        return self + o * -1

    def __mul__(self, k):
        return V(self.x * k, self.y * k)

    __rmul__ = __mul__

    def __truediv__(self, k):
        if k == 7:
            raise ValueError("by seven " + str(self.x))
        if k == 5:
            return None
        return V(self.x / k, self.y / k)

    def __mod__(self, o):
        return o if o != 3 else NotImplemented

    def __call__(self, t, more=None):
        if more is not None:
            return more
        return V(self.x + t, self.y)

    def size(self):
        return abs(self.x) + abs(self.y)

    def __repr__(self):
        return "V(%s, %s)" % (self.x, self.y)


class W(V):
    def __add__(self, o):
        return W(self.x + 1, self.y)

    def __radd__(self, o):
        return W(-o.x, 2)

    def __rmod__(self, o):
        return "W" + str(o)


class In:
    def __init__(self, n):
        self.n = n

    def __add__(self, k):
        return In(self.n + k)

    def __iadd__(self, k):
        if k % 11 == 10:
            return NotImplemented
        self.n += k
        return self

    def __and__(self, o):
        return self.n & o.n if isinstance(o, In) else NotImplemented

    def __or__(self, o):
        return float(self.n)

    def __repr__(self):
        return "In(" + str(self.n) + ")"


class Right:
    def __rtruediv__(self, o):
        return o

    def __radd__(self, o):
        return 3 if isinstance(o, V) else "right"

    def __rand__(self, o):
        return [type(o).__name__]

    def __repr__(self):
        return "Right"


class Spline:
    def __init__(self, points):
        self.points = points
        self.degree = len(points) - 1

    def __call__(self, u):
        d = list(self.points)
        for k in range(self.degree):
            for i in range(self.degree - k):
                d[i] = d[i] * (1 - u) + d[i + 1] * u
        return d[0]


def typed(n):
    a = V(1, 2.5)
    b = V(0.5, 3)
    s = 0
    for i in range(n):
        c = a - b
        a = c * 0.5 + b
        b = b - a * 0.25
        a = a + V(i % 3, -1)
        s += c.size() + (a / 2).y
    return s, a, b


def same(n):
    a = V(1, 2)
    for i in range(n):
        a = a + a
        if a.x > 1000:
            a = a - a
            a = a(i)
    return a


def minus(x, n):
    s = 0
    for i in range(n):
        x = -x
        s += x * i
        y = -(x + i)
        s -= y
    return s, x


def called(all, n):
    s = 0
    for i in range(n):
        o = all[i % len(all)]
        p = o(i * 0.125)
        s += p.x
        q = all[0](i % 4 / 4)
        s -= q.size()
    return s


def one_called(n):
    f = Spline([V(1, 2), V(3, 1), V(0.5, 0), V(2, 2)])
    g = V(1, 1)
    s = 0.0
    for i in range(n):
        s += f(i / n).x - (f(0.25) - f(0.5)).size()
        s += g(i).x
        if i % 50 == 9:
            s += len(g(1, "more"))
    return s


def mixed(xs, ys, n):
    out = []
    for i in range(n):
        x = xs[i % len(xs)]
        y = ys[i % len(ys)]
        try:
            r = x + y if i % 2 else x % y
            if i % 5 == 0:
                r = x / y
            if i % 7 == 0:
                r = x & y
            if i % 11 == 0:
                r = x | y
        except (TypeError, ValueError, ZeroDivisionError) as e:
            r = type(e).__name__ + " " + str(e)
        out.append(str(r))
    return " ".join(out)


def by_class(o, ys, n):
    v = V(3, 4)
    out = []
    for i in range(n):
        y = ys[i % len(ys)]
        try:
            out.append(str(v + y))
            out.append(str(v % y))
            out.append(str(v / y))
        except (TypeError, ValueError, ZeroDivisionError) as e:
            out.append(type(e).__name__ + " " + str(e))
        if i == n // 2 and o:
            o.extend(out)
    return " ".join(out)


def in_place(a, b, n):
    kept = a
    s = 0
    for i in range(n):
        try:
            a += i
            b += b
            s += (kept | 1) + (a | 1)
        except TypeError as e:
            s += len(str(e))
        if i % 9 == 8:
            a = a + 1
            b = b - b
    return s, a, kept, b


def raises(n):
    v = V(1, 2)
    s = 0
    for i in range(n):
        try:
            w = v / (i % 9 + 1)
            s += 1 if w is None else w.x
        except ValueError as e:
            s += len(str(e))
    return s


def deeper(v, d):
    if d == 0:
        return v
    return deeper(v + V(d, 1), d - 1) - v * 0.5


class Rec:
    def __init__(self, d):
        self.d = d

    def __add__(self, k):
        if self.d == 0:
            return k
        return Rec(self.d - 1) + (k + 1)

    def __sub__(self, k):
        return self - k


def deep():
    try:
        return Rec(1) - 1
    except RecursionError:
        return "deep"


def chosen(n, w):
    im = [[1] * 8 for i in range(8)]
    for i in range(n):
        x = int(i * 0.5) % 8
        if x == w:
            x -= 1
        im[x][8 - x - 1] = 0 if i % 3 else 2.5
        k = 1.0 if i & 1 else 2
        im[x][0] = k
    return im


class Own:
    def __init__(self, k):
        self.k = k

    def __add__(self, o):
        return self.k + 1

    def __call__(self, x):
        return self.k * x


def hidden(n):
    o = Own(2)
    s = 0
    for i in range(n):
        s += (o + 1) + o(3)
        if i == n // 2:
            o.__add__ = lambda x: 1000   # (an operator asks the class)
            o.__call__ = lambda x: 5
    return s


class Real:
    def __init__(self, x):
        self.x = x

    def __float__(self):
        self.x = self.x + 0.5
        return self.x


def reals(xs, n):
    """What a function of math is given that may be anything."""
    s = 0.0
    for i in range(n):
        x = xs[i % len(xs)]
        try:
            s += math.sqrt(x) + math.sqrt(x * 2.0 + i)
        except (TypeError, ValueError) as e:
            s += len(str(e))
        s += math.sqrt(i * i + 0.25) + math.floor(math.sqrt(i * 2))
    return round(s, 6)


def main():
    print(reals([1.5, 2.25], 200), reals([4, 2.0, True], 200), reals([Real(2.0), 3], 90), reals(["a", 1 << 70, -1.0, 2.5, None], 90))
    print(typed(300), same(200), minus(1.5, 300), minus(3, 300), minus(1 << 46, 90), minus((1 << 47) - 1, 7), minus(-(1 << 47), 7), minus(0.0, 3))
    f = Spline([V(1, 2), V(3, 1), V(0.5, 0), V(2, 2)])
    print(called([f, V(1, 2)], 300), called([f], 50), called([V(1, 1), lambda t: V(t, t), W(1, 2)], 90), one_called(300))
    some = [V(1, 2), W(3, 4), In(5), 7, 2.5, "a%s", None, Right(), [1, 2], (1,), True]
    print(mixed(some, [V(5, 6), 3, W(1, 1), 7, "b", Right(), 0, In(3), 5, None, (2,), [3]], 800))
    print(mixed([V(1, 2)], [V(5, 6), 2], 100), mixed([1, 2.5], [3, 0.5], 50), mixed(["a", "%s"], ["b"], 50))
    print(by_class([], [V(1, 2), 3, 4.5, V(3, 1)], 120))
    print(by_class([], [V(1, 2), W(1, 2), 5, 7, None, "s", Right(), 3, 0], 160))
    print(in_place(In(1), V(1, 2), 200), in_place(2.5, 1, 20), in_place(5, 1, 20), raises(200), deeper(V(1, 2), 40), Rec(30) + 1, deep())
    print(chosen(200, 7), chosen(60, 2.5), hidden(200))


main()
'''


DROPPED = '''
from collections.abc import Iterator


class Own(Exception):
    pass


class Box:
    def __init__(self, n):
        self.n = n
        self.left = 0

    def take(self, k):
        if k % 7 == 3:
            raise Own(str(k))
        return self.n + k


log = []


def look(d: dict[str, int], k: str) -> int:
    try:
        return d[k]
    except KeyError:
        return -1


def two(xs: list[int], i: int, by: int) -> int:
    was = 5
    try:
        was = xs[i]
        was = was // by
        was = was + 1000
    except IndexError:
        return was * 10
    except ZeroDivisionError:
        was = was * 100
    return was + i


def whole(k):
    try:
        n = int(k)
    except ValueError:
        n = len(k)
    else:
        n = n + 1
    return n


def inner(b, k):
    x = k
    try:
        try:
            x = b.take(k)
        except ValueError:
            x = -5
        finally:
            b.left = b.left + 1
    except Own:
        x = -x
    return x


def some(n, xs):
    """A generator with a clause, and one that is left early."""
    at = 0
    try:
        while at < n:
            try:
                yield xs[at] * 2
            except IndexError:
                yield -at
            at += 1
    finally:
        log.append(at)


def through(b, n):
    for i in range(n):
        try:
            yield b.take(i)
        except Own:
            continue
        except GeneratorExit:
            log.append(-i)
            raise


def again(b, k):
    try:
        return b.take(k)
    except Own:
        if k % 2:
            raise
        return 0


class P:
    def __init__(self, n: int) -> None:
        self.n = n


class It:
    def __init__(self, n: int) -> None:
        self.xs = [P(i) for i in range(n)]
        self.at = 0

    def __iter__(self) -> "It":
        return self

    def __next__(self) -> P:
        if self.at >= len(self.xs):
            raise StopIteration
        self.at += 1
        return self.xs[self.at - 1]


def entries(n: int) -> list[P]:
    try:
        return list(It(n))
    except OSError:
        return []


class G:
    """Generators that end by an exception of what went into them, one in the other."""

    def select(self, n: int, at: int) -> Iterator[int]:
        if at == 2:
            yield n
        else:
            yield from self.children(n, at + 1)

    def children(self, n: int, at: int) -> Iterator[int]:
        every = n == 3
        for e in entries(n):
            if every or e.n % 2 == 0:
                if at == 1:
                    yield e.n
                elif e.n > 1:
                    yield from self.select(e.n, at)


def main() -> None:
    t = 0
    for i in range(300):
        for x in G().select(i % 9, i % 3):
            t += x
    print(t)
    d = {"a": 1, "b": 2}
    b = Box(3)
    xs = [4, 8, 15, 16, 23, 42]
    total = 0
    keys = ["a", "c", "b", "7", "x1"]
    for i in range(700):
        total += look(d, keys[i % 5]) + two(xs, i % 8, i % 5) + whole(keys[i % 5] if i % 3 else str(i))
        total += inner(b, i % 50)
        try:
            total += again(b, i)
        except Own as e:
            total += len(str(e))
        s = 0
        for x in some(8, xs):
            s += x
            if s > 60 + i % 90:
                break
        for x in through(b, 12):
            s += x
            if x == 3 + i % 15:
                break
        total += s
        if i % 100 == 0:
            print(i, total, s, b.left, len(log), log[-3:])
    print(total, b.left, sum(log), len(log))


main()
'''

# Threads of the program's: each goes through generators, exceptions, calls of each depth, locks and sleeps, and has to find its own
# state where it left it. What is shared is added up; the order of the threads is not seen
THREADED = '''
import sys
import threading
import time


class Own(Exception):
    pass


class Cell:
    def __init__(self, v):
        self.v = v
        self.next = None

    def add(self, k):
        self.v = self.v + k
        return self.v


lock = threading.Lock()
shared = {"n": 0}


def steps(n, k):
    for i in range(n):
        try:
            if (i + k) % 7 == 0:
                raise Own(str(i))
            yield i * k
        except Own as e:
            yield len(str(e)) + handled()


def handled():
    e = sys.exc_info()[1]
    return 0 if e is None else 100 if isinstance(e, Own) else 10000


def deep(n, c):
    if n == 0:
        return c.add(1)
    with_lock(c, n)
    return deep(n - 1, c) + 1


def with_lock(c, n):
    if n % 16 == 0:
        with lock:
            shared["n"] = shared["n"] + 1
            c.add(0)


def chain(n):
    first = None
    for i in range(n):
        c = Cell(i)
        c.next = first
        first = c
    s = 0
    while first is not None:
        s += first.v
        first = first.next
    return s


def sleeps(i):
    time.sleep(0)
    return i


def work(k, out):
    s = 0
    c = Cell(k)
    for r in range(60):
        for x in steps(20, k):
            s = (s * 3 + x) % 1000003
        s += deep(40, c) + chain(25 + k)
        try:
            for x in steps(9, k):
                if x > 20 + r % 9:
                    raise Own("x")
                s += sleeps(x)
        except Own:
            s += handled()
        xs = [str(i % (k + 2)) for i in range(30)]
        s += len("".join(xs)) + len(set(xs))
    out[k] = s


def limits(k, out):
    def down(n):
        return 1 if n == 0 else 1 + down(n - 1)

    s = 0
    for r in range(40):
        s += down(300)
    out[k] = s


def main():
    for rounds in range(3):
        out = {}
        ts = [threading.Thread(target=work, args=(k, out)) for k in range(5)] + [threading.Thread(target=limits, args=(k, out)) for k in (50, 51)]
        for t in ts:
            t.start()
        main_own = {}
        work(9, main_own)
        for t in ts:
            t.join()
        print(sorted(out.items()), main_own, shared["n"])


main()
'''


def divided(seed: int = 7) -> str:
    """// and % by constants, in loops over numbers at the ends of what a small int holds and beside multiples; and where a number is known not to be negative."""
    r = random.Random(seed)
    by = [3, 5, 7, 10, 11, 60, 100, 641, 1000, 7919, 65537, 10**9, 1000000007, (1 << 30) - 1, (1 << 30) + 3, (1 << 31) + 11, 8, 1024, -3, -10, *[r.randrange(3, 1 << r.randrange(3, 31)) for _ in range(12)]]
    ends = [0, 1, 46, 47, 48, 60, 61, 62, 63, 64, 70]
    lines = ["def numbers() -> list[int]:", "    xs: list[int] = []", f"    for k in {ends}:", "        for e in range(-3, 4):", "            xs.append((1 << k) + e)", "            xs.append(-(1 << k) + e)",
             f"    for d in {by}:", "        for k in [1, 2, 12345, (1 << 61) // abs(d)]:", "            for e in [-1, 0, 1]:", "                xs.append(d * k + e)", "                xs.append(-d * k + e)", "    return xs", ""]
    for i, d in enumerate(by):
        lines += ["", f"def of{i}(xs: list[int]) -> tuple[int, int, int]:", "    h = 0", "    bad = 0", "    up = 0", "    for x in xs:", f"        q = x // {d}", f"        m = x % {d}",
                  f"        if q * {d} + m != x:", "            bad += 1", "        h = (h * 31 + q * 7 + m) % 1000003", "        if x > 0:", f"            up = (up * 3 + x // {d} + x % {d}) % 1000003", "    return h, bad, up", ""]
    lines += ["", "def main() -> None:", "    xs = numbers()", "    for _ in range(3):", *[f"        print({d}, of{i}(xs))" for i, d in enumerate(by)], "", "", "main()", ""]
    return "\n".join(lines)


def truths(seed: int = 5, functions: int = 40) -> str:
    """Questions of truth values that are fields, made of `and`, `or`, `not` and comparisons, asked and stored: each with every value of the six
    (snkbe/truths.py)."""
    r = random.Random(seed)

    def one(depth: int) -> str:
        k = r.randrange(8) if depth else 9
        if k < 3:
            return f"({one(depth - 1)} and {one(depth - 1)})"
        if k < 6:
            return f"({one(depth - 1)} or {one(depth - 1)})"
        if k == 6:
            return f"(not {one(depth - 1)})"
        if k == 7:
            return r.choice(["o.n > 3", "n == o.n", f"({one(depth - 1)} == o.{r.choice('abcdef')})"])
        return f"{r.choice(['', 'not '])}{r.choice(['o', 'o', 'o.next'])}.{r.choice('abcdef')}"

    lines = ["class T:", "    def __init__(self, k: int) -> None:"]
    lines += [f"        self.{x} = k & {1 << i} != 0" for i, x in enumerate("abcdef")]
    lines += ["        self.n = k % 7", "        self.next: T = self", "", ""]
    for i in range(functions):
        lines += [f"def f{i}(o: T, n: int) -> int:", "    s = 0", f"    if {one(3)}:", "        s += 1", f"    o.{r.choice('abcdef')} = {one(3)}", f"    while {one(2)} and s < 5:"]
        lines += ["        s += 2", f"        o.next.{r.choice('abcdef')} = {one(2)}", f"    b = {one(3)}", f"    if b or {one(1)}:", "        s += 10", "    return s + (100 if b else 0)", "", ""]
    lines += ["def main() -> None:", "    for turn in range(3):", "        all = [T(k) for k in range(64)]", "        for k in range(64):", "            all[k].next = all[k * 5 % 64 if turn else k]", "        s = 0", "        for o in all:"]
    lines += [f"            s = (s * 3 + f{i}(o, turn)) % 1000003" for i in range(functions)]
    lines += ["        print(s, [(o.a, o.b, o.c, o.d, o.e, o.f) for o in all[:9]])", "", "", "main()", ""]
    return "\n".join(lines)


APART = '''
class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def __iter__(self):
        yield self.x
        yield self.y


def pairs(rows, n):
    s = 0
    for i in range(n):
        for a, b in rows:
            s += a * i - b
    return s


def nested(rows, n):
    t = 0.0
    for i in range(n):
        for ([x, y, z], v, m), (k, name) in rows:
            d = x - y * z
            v[0] += d * m
            v[1] -= k
            t += v[0] + len(name)
    return t


def steps(it, n):
    # (an iterator gives each value once, whatever is left between)
    out = []
    for i in range(n):
        a, b = it
        out.append((a, b, i))
    return out


def counted():
    k = 0
    while True:
        k += 1
        yield k if k % 7 else str(k)


class Two:
    def __init__(self):
        self.g = counted()

    def __iter__(self):
        return iter([next(self.g), next(self.g)])


def swapped(a, b, n):
    for i in range(n):
        a, b = b, a
        if i % 5 == 0:
            a, b = (b, i)
    return a, b


def same(a, n):
    for i in range(n):
        a, a = a
        a = (a, i)
    return a


def fields(p, rows):
    for r in rows:
        p.x, p.y = r
        p.x, q = p.y, r
    return p.x, p.y, q


def caught(rows):
    out = []
    for r in rows:
        try:
            a, b, c = r
            out.append(a + b + c)
        except (TypeError, ValueError) as e:
            out.append(type(e).__name__ + ": " + str(e))
    return out


def starred(rows):
    s = 0
    for r in rows:
        a, *b = r
        s += a + len(b)
    return s


def grows(rows, n):
    # (a list that is taken apart has other lengths and kinds of items as it goes)
    out = []
    for i in range(n):
        for r in rows:
            try:
                a, b = r
                if i % 3 == 1:
                    r.append(a)
                elif i % 3 == 2:
                    r.pop()
                    r[0], r[1] = b, a
                out.append(a)
            except ValueError:
                r.pop()
    return len(out), rows


def zipped(xs, ys, n):
    s = 0
    for _ in range(n):
        for a, b in zip(xs, ys):
            s += a * b
        for i, (a, b) in enumerate(zip(ys, xs)):
            s -= i * a + b
        for k, v in dict(zip(xs, ys)).items():
            s ^= k + int(v)
    return s


class A:
    def __init__(self, v):
        self.v = v
        self.next = None

    def name(self):
        return "A"


class B:
    def __init__(self, v):
        self.pad = 0
        self.v = v
        self.next = None

    def name(self):
        return "B" + str(self.v)


class C(A):
    def __init__(self, v):
        self.w = 1.5
        A.__init__(self, v)


class D:
    def __init__(self, v):
        self.a = self.b = self.c = None
        self.next = None
        self.v = v
        self.name = lambda: "own"


class E(D):
    @property
    def twice(self):
        return self.v * 2


class F:
    v = "F"
    next = None
    name = "no method"


def made(kind, v):
    if kind == "A":
        return A(v)
    if kind == "B":
        return B(v)
    if kind == "C":
        return C(v)
    return D(v) if kind == "D" else E(v)


def ring(kinds, n):
    first = at = made(kinds[0], 0)
    for i in range(1, n):
        x = made(kinds[i % len(kinds)], i)
        at.next = x
        at = x
    at.next = first
    return first


def summed(x, n):
    # (up to six classes at one place; a name that is a field, a method, a property or a class's)
    s = 0
    for i in range(n):
        v = x.v
        if isinstance(v, int):
            s += v
            x.v = v ^ 1
        x = x.next
        if x is None:
            break
    return s


def named(x, n):
    out = []
    for i in range(n):
        f = x.name
        out.append(f() if callable(f) else f)
        x = x.next
    return "".join(out[-20:])


def bits(a, b, n):
    s = 0
    for i in range(n):
        s ^= (a & i) | (b ^ i)
        s |= i & 3
        s &= (1 << 20) - 1
        a = a ^ s
        if i % 50 == 49:
            a, b = b, a
    return s, a, b


def main():
    for kinds in ("A", "AB", "ABC", "ABCD", "ABCDE", "BEADCAB"):
        x = ring(kinds, 12)
        print(summed(x, 90), named(x, 90), summed(x, 7), x.v)
    x = ring("ABC", 5)
    x.next.next.next = F()
    print(summed(x, 90))
    print(bits(5, 9, 200), bits(-5, 1 << 46, 200), bits(1 << 61, -(1 << 62), 200), bits(True, 3, 120), bits(1 << 70, 3, 120))
    for a, b in ((1.5, 2), ({1, 2}, {2, 3})):
        try:
            print(bits(a, b, 3))
        except TypeError as e:
            print(e)
    rows = [(1, 2), (3, 4), [5, 6], (7, 8)]
    print(pairs(rows, 40), pairs(rows + [(1.5, 2)], 40), pairs([(True, 1 << 70), (2 ** 47, -(2 ** 47))], 30))
    bodies = [(([1.0, 2.0, 3.0], [0.5, 1], 2.0), (i, "n" * i)) for i in range(4)]
    print(nested(bodies, 50), bodies)
    bodies = [(([i, 2, 3], [0, 1], 2), (i, "n" * i)) for i in range(4)]
    print(nested(bodies, 50), bodies)
    print(steps(Two(), 60))
    print(steps(Point(1, "b"), 3), steps("xy", 3), steps({1: 2, 3: 4}, 3), steps(range(2), 30))
    print(swapped(1, "b", 77), swapped(1.5, 2, 30), same((1, 2), 30))
    print(fields(Point(0, 0), [(1, 2), [3.5, 4], ("a", None)] * 12))
    print(caught([(1, 2, 3), [1.5, 2, 3], "abc", (1, 2), [1, 2, 3, 4], 5, None, (1, "x", 2), {1, 2, 3}, Point(1, 2), [[1], [2], [3]]] * 6))
    print(starred([(1, 2, 3), [4], "5" and (5, 6)] * 20))
    print(grows([[1, 2], ["a", "b"], [1.5, None]], 30))
    print(zipped([1, 2, 3, 4], [5, 6, 7.5, 8], 1 + 0 * 30) if False else zipped([1, 2, 3, 4], [5, 6, 7, 8], 30))


main()
'''

GRAPHS = '''
from __future__ import annotations


class Node:
    def __init__(self, v: int, before: Node | None) -> None:
        self.v = v
        self.before = before
        self.after: Node | None = None
        self.near: list[Node] = []


def made(n: int) -> Node:
    first = Node(0, None)
    at = first
    for i in range(1, n):
        x = Node(i, at)
        at.after = x
        x.near.append(at)
        at = x
    return first


def deep(x: Node | None, d: int) -> int:
    if x is None or d == 0:
        return 0
    return x.v + deep(x.after, d - 1) + len(x.near)


def walked(x: Node | None) -> int:
    s = 0
    while x is not None:
        s += x.v + len(x.near)
        x = x.after
    return s


def round_(k: int) -> int:
    first = made(200000)
    s = deep(first, 5 + k % 3 * 300)
    for i in range(3):
        s += walked(first)
    return s


def main() -> None:
    s = 0
    for k in range(30):
        s += round_(k)
    print(s)


main()
'''


def memory(t: Runner, d: Path) -> int:
    """Each round makes a graph and lets go of it: 125 MB at the most with units, and 290 where old registers of frames that ended kept rounds alive."""
    src = d / "graphs.py"
    src.write_text(GRAPHS)
    image = t.image(src)
    assert image is not None
    bad = 0
    for mode in ["1000", "1000,wait", "1"]:
        p = subprocess.Popen([t.shvm, str(image)], env=dict(os.environ, SNAKEHEAD_VM_MIR=mode), stdout=subprocess.DEVNULL, cwd=d)
        _, status, used = os.wait4(p.pid, 0)
        p.returncode = os.waitstatus_to_exitcode(status)
        peak = used.ru_maxrss // 1024
        print(f"memory: {mode}: exit {p.returncode}, {peak} MB")
        bad += p.returncode != 0 or peak > 200
    return bad


MODES = ["1", "1,late=0", "1,late=1,fail=-2,every=8", "2,regs=2", "1,regs=4", "1,fail=-2,every=4", "1,fail=-2,every=16,regs=3", "20,fail=-2,every=8"]


def randoms(t: Runner, d: Path, first: int, seeds: int, lose: bool) -> int:
    t.patience = 1.5  # (numbers that grow without end, a list of objects that goes round)

    def one(seed: int) -> tuple[int, str, int]:
        r = random.Random(seed)
        src = d / f"r{seed}.py"
        src.write_text(Program(r, t.lists or t.dynamic, t.dynamic, t.objects or t.calls, t.calls).text())
        image = t.image(src)
        if image is None:
            return seed, "no image", 0
        want = t.run(image, "off", "", d)
        loops = 0
        if want[0] == -999:
            return seed, "slow", 0
        for m in [x + ",lose" for x in MODES] if lose else MODES + [f"1,fail={r.randrange(12)}" for _ in range(3)]:
            got = t.run(image, "1", m, d)
            loops += got[3][0]
            if got[0] == -999:
                return seed, "slow", 0
            if got[:3] != want[:3]:
                return seed, f"differs: {m}: exit {got[0]} against {want[0]}", loops
        return seed, "the same", loops

    count: collections.Counter[str] = collections.Counter()
    loops = 0
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for seed, what, n in ex.map(one, range(first, first + seeds)):
            count[what.split(":")[0]] += 1
            loops += n
            if what.startswith("differs") and not lose:
                print("seed", seed, what)
    print("lose:" if lose else "random:", dict(count), f"{loops} loops compiled")
    return count["same"] if lose else count["differs"]


def corpus(t: Runner, d: Path, images: Path | None) -> int:
    t.patience = 30  # (compiling a large module takes seconds)
    programs = [p for where in ("tests/corpus", "tests/cases", "tests/vm/cases") for p in sorted((ROOT / where).glob("*.py"))]
    modes = ["1", "1,fail=-2,every=4", "1,regs=4", "1,late=0", "1,late=1", "30", "1,throws=2"]  # (30: the baseline has notes of what it met by then)

    def one(p: Path) -> tuple[str, str, int]:
        out = (images or d) / (p.parent.name + "_" + p.stem + ".shbc")
        none = out.with_suffix(".none")
        if images is None or not out.exists() and not none.exists():
            r = subprocess.run([t.snakehead, "build", "--vm", str(p), "-o", str(out)], capture_output=True, cwd=ROOT)
            if r.returncode != 0:
                none.touch()
        if none.exists():
            return p.name, "no image", 0
        # (a directory of its own, empty at each run: some write files, and two may give theirs the same name)
        own = d / (p.parent.name + "_" + p.stem)

        def run(mode: str) -> tuple[int, str, str, tuple[int, ...]]:
            shutil.rmtree(own, ignore_errors=True)
            own.mkdir()
            return t.run(out.absolute(), "1", mode, own)

        want = run("")
        if want[0] == -999:
            return p.name, "slow", 0
        if run("") != want:
            return p.name, "differs from itself", 0
        loops = 0
        for m in modes:
            got = run(m)
            loops += got[3][0]
            if got[:3] != want[:3]:
                return p.name, f"differs: {m}: exit {got[0]} against {want[0]}", loops
        return p.name, "the same", loops

    count: collections.Counter[str] = collections.Counter()
    loops = having = 0
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        for name, what, n in ex.map(one, programs):
            count[what.split(":")[0]] += 1
            loops += n
            having += n > 0
            if what.startswith("differs:"):
                print(name, what)
    print("corpus:", dict(count), f"{loops} loops compiled, in {having} programs")
    return count["differs"]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", choices=["two", "same", "functions", "methods", "values", "anys", "makes", "slices", "generators", "mixed", "cases", "entries", "apart", "operators", "truths", "dropped", "threads", "divided", "memory", "random", "lose", "corpus"])
    ap.add_argument("--shvm", required=True)
    ap.add_argument("--snakehead", required=True)
    ap.add_argument("--seeds", type=int, default=100)
    ap.add_argument("--first", type=int, default=0)
    ap.add_argument("--patience", type=float, default=5.0, help="the seconds that a run may take (the stress collector needs more)")
    ap.add_argument("--more", default="", help="added to each way SNAKEHEAD_VM_MIR is set: ,why")
    ap.add_argument("--images", type=Path, help="corpus: where to keep the images from run to run (of the same compiler)")
    ap.add_argument("--lists", action="store_true", help="random programs with lists too")
    ap.add_argument("--dynamic", action="store_true", help="... without hints, ints and floats mixed")
    ap.add_argument("--objects", action="store_true", help="... with fields, None and `is`")
    ap.add_argument("--calls", action="store_true", help="... and calls of functions and methods")
    a = ap.parse_args()
    t = Runner(str(Path(a.shvm).resolve()), str(Path(a.snakehead).resolve()), a.more)
    t.patience = a.patience
    t.lists = a.lists
    t.dynamic = a.dynamic
    t.objects = a.objects
    t.calls = a.calls
    if a.images is not None:
        a.images = a.images.resolve()
        a.images.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        if a.what in ["two", "same", "functions", "methods", "values", "anys", "makes", "slices", "generators", "mixed", "cases", "entries"]:
            bad = one_program(t, d, "mixed_anys", MIXED_ANYS, "--mode=python") if a.what == "mixed" else one_program(t, d, "two", TWO) if a.what == "two" else one_program(t, d, a.what, {"same": SAME, "functions": FUNCTIONS, "methods": METHODS, "values": VALUES, "anys": ANYS, "makes": MAKES, "slices": SLICES, "generators": GENERATORS, "cases": CASES, "entries": ENTRIES}[a.what])
            if a.what == "makes":
                bad += one_program(t, d, "makes_anys", MAKES_ANYS, "--mode=python")
            if a.what == "slices":
                bad += one_program(t, d, "slices_bounds", SLICES_BOUNDS) + one_program(t, d, "slices_bounds_anys", SLICES_BOUNDS, "--mode=python")
                bad += one_program(t, d, "slices_anys", SLICES_ANYS, "--mode=python")
            if a.what == "generators":
                bad += one_program(t, d, "generators_anys", GENERATORS_ANYS, "--mode=python")
            if a.what == "entries":
                bad += one_program(t, d, "entries_anys", ENTRIES_ANYS, "--mode=python")
            if a.what == "cases":
                bad += one_program(t, d, "cases_anys", CASES_ANYS, "--mode=python") + one_program(t, d, "cases_named", CASES_NAMED, "--mode=python")
        elif a.what == "apart":
            bad = one_program(t, d, "apart_anys", APART, "--mode=python")
        elif a.what == "operators":
            bad = one_program(t, d, "operators_anys", OPERATED, "--mode=python")
        elif a.what == "truths":
            bad = one_program(t, d, "truths", truths())
        elif a.what == "divided":
            bad = one_program(t, d, "divided", divided()) + one_program(t, d, "divided_anys", divided(8), "--mode=python")
        elif a.what == "threads":
            bad = one_program(t, d, "threads", THREADED, "--mode=python")
        elif a.what == "dropped":
            bad = one_program(t, d, "dropped", DROPPED, "--mode=python")
        elif a.what == "memory":
            bad = memory(t, d)
        elif a.what == "corpus":
            bad = corpus(t, d, a.images)
        else:
            bad = randoms(t, d, a.first, a.seeds, a.what == "lose")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
