"""A frozen dataclass or a NamedTuple of values with an `__eq__` of its own that may say that an object is not equal to itself:
a container asks whether the two are the same object before it calls the `__eq__`, so the class is held by reference, not by
value. `Plain`'s `__eq__` is sure of itself, and it is held by value."""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import NamedTuple


@dataclass(frozen=True)
class Never:
    x: int

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class Close:
    """Within an ulp or so: equal to itself but for a nan or an infinity less itself."""
    at: float

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Close) and abs(self.at - other.at) < 1e-9

    def __hash__(self) -> int:
        return 1


@dataclass(frozen=True)
class Signed:
    """0.0 and -0.0 are told apart."""
    pair: Close
    v: float

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Signed) and self.v == other.v and math.copysign(1.0, self.v) == math.copysign(1.0, other.v)

    def __hash__(self) -> int:
        return 2


@dataclass(frozen=True)
class Plain:
    x: int
    y: int
    note: float = 0.5

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Plain):
            return NotImplemented
        return (self.x, self.y) == (other.x, other.y)

    def __hash__(self) -> int:
        return self.x


@dataclass(frozen=True)
class Two:
    a: Never
    b: int


class Point(NamedTuple):
    x: int
    y: int

    def __eq__(self, other: object) -> bool:
        return False

    def __hash__(self) -> int:
        return self.x


class Hashed(NamedTuple):
    x: int
    name: str

    def __hash__(self) -> int:
        return self.x


def never() -> None:
    n = Never(1)
    ns = [n, Never(2)]
    print(n == n, n != n, n in ns, Never(3) in ns, ns.index(n), [n, n].count(n))
    print([n] == [n], [n] != [n], (n, 1) == (n, 1), (n, 1) == (Never(2), 1))
    ns.remove(n)
    print(len(ns), n in ns)
    print(Never(1) in [n], [n].count(Never(1)), [n] == [Never(1)], (n, 1) == (Never(1), 1), n is n)
    m = Plain(1, 2)
    print(m == m, m in [m], Plain(1, 2, 1.5) in [m], Plain(1, 3) in [m], len({m, Plain(1, 2), Plain(2, 2)}))
    d = {n: "one"}
    print(d[n], n in d, d.get(Never(4), "none"), len({n, n, Never(5)}))
    d[n] = "two"
    print(len(d), {1: n} == {1: n})


def close() -> None:
    c = Close(math.inf)
    print(c == c, c in [c], c in [Close(1.0)], Close(1.0) in [Close(1.0 + 1e-12)], [c] == [c], len({c, c}))
    n = Close(math.nan)
    print(n == n, n in [n], {n: 1}[n])


def signed() -> None:
    a, b = Signed(Close(1.0), 0.0), Signed(Close(1.0), -0.0)
    print(a in [b], a in [a], [a, b].index(b), a == b, a == a)
    c = Signed(Close(math.nan), math.nan)
    print(c == c, c in [a, c], [c].count(c), Signed(Close(1.0), 0.0) in [a], Close(math.inf) in [Close(math.inf)])


def point() -> None:
    t = Two(Never(1), 2)
    print(t == t, t == Two(Never(1), 3), t in [t], [t] == [t], {1: t} == {1: t}, {t: 5}[t], Two(Never(1), 2) in [t], Two(Never(1), 2) == t)
    p = Point(1, 2)
    print(p == p, p in [p], [Point(3, 4), p].index(p), {p: 1}[p], (p, 0) == (p, 0))
    h = Hashed(1, "a")
    print({h: 1}[Hashed(1, "a")], Hashed(1, "b") in {h}, h in [h], h == h)


never()
close()
signed()
point()
