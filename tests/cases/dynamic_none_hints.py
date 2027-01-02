# SPDX-License-Identifier: MIT
# snakehead: mode=python
# None where a hint of dynamic code says another type: it passes, as in CPython, and what is done with it there says what is wrong
# (parameters, results, locals, fields, a dataclass, overrides, functions given as values).
from dataclasses import dataclass
from typing import Callable, Iterator


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def next(self, by: int) -> int:
        return self.n + by


class Shape:
    def name(self, p: P) -> str:
        return "shape " + str(p.n)

    def find(self, i: int) -> P:
        return P(i)


class Round(Shape):
    def name(self, p: P) -> str:
        return "round " + str(p)

    def find(self, i: int) -> P:
        return pick(i)


class Box:
    def __init__(self, p: P) -> None:
        self.p = p
        self.best: P = p
        self.seen: list[P] = []

    def keep(self, p: P) -> None:
        self.best = p
        self.seen.append(p)


@dataclass
class Pair:
    a: P
    b: int


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def pick(i: int) -> P | None:
    return P(i) if i > 0 else None


def num(i: int) -> int | None:
    return i if i > 0 else None


def word(i: int) -> str | None:
    return "w" * i if i > 0 else None


def returned(i: int) -> P:
    return pick(i)


def given(p: P, q: P, k: int = 0) -> int:
    print("given", p is None, q is None)
    return q.n


def many(*ps: P) -> int:
    return sum(1 if p is None else p.n for p in ps)


def local(i: int) -> int:
    p: P = pick(i)
    if p is None:
        print("none here")
    return p.next(1)


def text(s: str) -> int:
    return len(s)


def joined(s: str) -> str:
    return s + "."


def half(x: float) -> float:
    return x / 2


def all_of(n: int) -> Iterator[P]:
    for i in range(n):
        yield pick(i)


def each(xs: list[P | None], f: Callable[[P], None]) -> None:
    for x in xs:
        f(x)


def show(p: P) -> None:
    print("show", p if p is None else p.n)


def give(f: Callable[[int], P], i: int) -> P:
    return f(i)


tried(lambda: returned(0) is None)
tried(lambda: returned(2).n)
tried(lambda: returned(0).n)
tried(lambda: given(pick(1), pick(0)))
tried(lambda: given(pick(0), pick(3)))
tried(lambda: given(pick(0), q=pick(0), k=num(0)))
tried(lambda: many(pick(0), P(4), pick(0)))
tried(lambda: local(3))
tried(lambda: local(0))
tried(lambda: text(word(3)))
tried(lambda: text(word(0)))
tried(lambda: joined(word(0)))
tried(lambda: half(num(0)))
tried(lambda: half(num(3)))
tried(lambda: [p is None for p in all_of(3)])
each([P(1), None], show)
tried(lambda: give(pick, 0))
tried(lambda: give(pick, 5).n)
b = Box(pick(0))
print(b.p is None, b.best is None)
b.keep(pick(4))
b.keep(pick(0))
print(len(b.seen), b.seen[1] is None, b.seen[0].n)
tried(lambda: b.best.n)
tried(lambda: b.best.next(2))
d = Pair(pick(0), num(0))
print(d)
tried(lambda: d.b + 1)
shapes: list[Shape] = [Shape(), Round()]


def shaped(s: Shape) -> None:
    tried(lambda: s.name(pick(0)))
    tried(lambda: s.find(0) is None)
    tried(lambda: s.find(0).n)


for s in shapes:
    shaped(s)
