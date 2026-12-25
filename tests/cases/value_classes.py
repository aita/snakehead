"""Ordinary classes whose objects nothing changes nor compares by identity: held by value, as frozen dataclasses are
(docs/design/value-classes.md)."""
from __future__ import annotations

import math
from dataclasses import dataclass


class Vec:
    """Three floats."""

    def __init__(self, x: float, y: float, z: float = 0.0) -> None:
        self.x = x
        self.y = y
        self.z = z

    def __add__(self, o: Vec) -> Vec:
        return Vec(self.x + o.x, self.y + o.y, self.z + o.z)

    def __neg__(self) -> Vec:
        return Vec(-self.x, -self.y, -self.z)

    def dot(self, o: Vec) -> float:
        return self.x * o.x + self.y * o.y + self.z * o.z

    def unit(self) -> Vec:
        n = math.sqrt(self.dot(self))
        if n > 0.0:
            return Vec(self.x / n, self.y / n, self.z / n)
        return self

    def __repr__(self) -> str:
        return f"<{self.x:.2f} {self.y:.2f} {self.z:.2f}>"


class Ray:
    def __init__(self, org: Vec, dir: Vec) -> None:
        self.org = org
        self.dir = dir

    def at(self, t: float) -> Vec:
        return Vec(self.org.x + self.dir.x * t, self.org.y + self.dir.y * t, self.org.z + self.dir.z * t)


class Big:
    """Its ints may be of any size: a value with references in it."""

    def __init__(self, n: int, on: bool) -> None:
        self.n = n
        self.on = on

    def times(self, k: int) -> Big:
        waste = [str(i) for i in range(50)]
        return Big(self.n * k + len(waste) - 50, not self.on)

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Big) and self.n == o.n


class Money:
    def __init__(self, cents: int) -> None:
        self.cents = cents

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Money) and self.cents == o.cents

    def __lt__(self, o: Money) -> bool:
        return self.cents < o.cents

    def __str__(self) -> str:
        return f"${self.cents / 100:.2f}"

    def __repr__(self) -> str:
        return f"Money({self.cents})"


class Bare:
    def __init__(self, a, b):
        self.b = b
        self.a = a

    def swapped(self):
        return Bare(self.b, self.a)


class Body:
    """An object that holds values."""

    def __init__(self, at: Vec) -> None:
        self.at = at
        self.last: Vec | None = None
        self.trail: list[Vec] = []

    def move(self, by: Vec) -> None:
        self.trail.append(self.at)
        self.last = self.at
        self.at = self.at + by


@dataclass(frozen=True)
class Tag:
    n: int


class Slot:
    """Read again after a test for None that something has undone."""

    def __init__(self) -> None:
        self.at: Vec | None = Vec(1.0, 2.0)
        self.tag: Tag | None = Tag(3)

    def clear(self) -> None:
        self.at = None
        self.tag = None

    def read(self, how: int) -> None:
        try:
            if self.at is not None and self.tag is not None:
                print(self.at.x, self.at.unit(), self.tag.n)
                self.clear()
                if how == 0:
                    print(self.at.x)
                elif how == 1:
                    print(self.at.unit())
                else:
                    print(self.tag.n)
        except AttributeError as e:
            print(e)


ORIGIN = Vec(0.0, 0.0)


def far(r: Ray, n: int) -> Vec:
    return r.at(1.0) if n == 0 else far(Ray(r.at(1.0), r.dir), n - 1)


def pair(n: int) -> tuple[Vec, Big]:
    return Vec(float(n), 1.0), Big(n, True)


def fails(x: float) -> Vec:
    if x < 0:
        raise ValueError(f"negative: {x}")
    return Vec(x, x, x)


class P:
    def __init__(self, x: int) -> None:
        self.x = x


def lists() -> None:
    """What a list or a dict does with its objects and compares none."""
    xs = [P(i) for i in range(9)]
    ys = xs[2:5]
    xs.pop()
    xs.pop(0)
    xs.insert(1, P(7))
    xs.extend(ys)
    xs += ys
    xs.reverse()
    zs = xs.copy()
    zs2 = list(xs)
    xs.clear()
    del zs[0]
    zs[1:3] = ys
    a, b = ys[0], ys[1]
    a, b = b, a
    t = tuple(ys)
    first, *rest = zs2
    for i, p in enumerate(ys):
        print(i, p.x)
    for p, q in zip(ys, zs):
        print(p.x + q.x)
    for p in reversed(ys):
        print(p.x)
    big = max(ys, key=lambda p: p.x)
    ys.sort(key=lambda p: -p.x)
    ws = sorted(zs, key=lambda p: p.x)
    d = {"a": a}
    g = d.get("a")
    print(d.pop("a").x, [w.x for w in ws], big.x, len(t), first.x, len(rest), a.x, b.x)
    if g is not None:
        print(g.x)
    if ys:
        print(any(p.x > 3 for p in ys), sum(p.x for p in ys))
    m = list(map(lambda p: p.x, ys))
    n = [p for p in filter(lambda p: p.x > 2, ys)]
    print(m, len(n))



class Pt:
    def __init__(self, n: int) -> None:
        self.n = n

    def plus(self, k: int) -> int:
        return self.n * 100 + k


class Cell:
    def __init__(self, p: Pt) -> None:
        self.p = p


now = Pt(1)


def change(xs: list[Pt], c: Cell) -> int:
    """Puts other objects where the first argument was read from, and moves the list's room."""
    global now
    xs[0] = Pt(xs[0].n + 1)
    for i in range(40):
        xs.append(Pt(i))
    c.p = Pt(c.p.n + 1)
    now = Pt(now.n + 1)
    return len(xs)


def show(p: Pt, k: int, q: Pt) -> None:
    print(p.n, k, q.n)


def order() -> None:
    """What was read before a call in the same expression is what it was then."""
    xs = [Pt(1)]
    c = Cell(Pt(1))
    show(xs[0], change(xs, c), xs[0])
    show(c.p, change(xs, c), c.p)
    show(now, change(xs, c), now)
    print(xs[0].plus(change(xs, c)), c.p.plus(change(xs, c)), now.plus(change(xs, c)))
    a, k, b = xs[0], change(xs, c), xs[0]
    print(a.n, k, b.n)
    both = [xs[0], Pt(change(xs, c)), xs[0], c.p]
    print([p.n for p in both])
    for p in xs[:2]:
        print(p.n, change(xs, c), p.n)
    show(xs[0] if change(xs, c) > 0 else now, change(xs, c), xs[0])


def main() -> None:
    body = Body(ORIGIN)
    for i in range(5):
        body.move(Vec(float(i), 1.0, 0.5))
    print(body.at, body.last, body.trail, len(body.trail), body.trail[2].y)
    if body.last is not None:
        print(body.last.unit(), -body.last)
    print(ORIGIN, ORIGIN.unit())
    print(far(Ray(ORIGIN, Vec(1.0, 2.0, 3.0)), 6))
    b = Big(3, False)
    kept: list[Big] = []
    for i in range(1, 40):
        b = b.times(i * 1000003)
        kept.append(b)
    print(b.n, b.on, sum(k.n for k in kept), kept[10].n)
    v, g = pair(7)
    print(v, g.n, g == Big(7, False), g == Big(8, True))
    a, c = Money(250), Money(99)
    print(a, c, [a, c], a == c, a < c, c < a, f"{a} and {c!r}", str(a) + repr(c))
    s = Bare(1.5, 2.5).swapped()
    print(s.a, s.b)
    try:
        print(fails(1.0))
        print(fails(-1.0))
    except ValueError as e:
        print(e)
    grid = [[Vec(float(i), float(j)) for j in range(3)] for i in range(3)]
    grid[1][1] = grid[0][2]
    print(grid[1][1], sum((p.dot(p) for row in grid for p in row), 0.0))
    for how in range(3):
        Slot().read(how)
    names = {"a": v, "b": ORIGIN}
    names["c"] = names["a"] + Vec(1.0, 1.0, 1.0)
    print(names["c"], len(names))
    lists()
    order()


main()
