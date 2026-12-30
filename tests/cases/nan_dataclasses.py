"""A dataclass, a NamedTuple and a TypedDict that hold a nan, compared with themselves and found again: CPython's are the same
object, and one held by value here has the same bits (SPEC.md 4.3 row 8a). Floats in keys that are hashed by their fields."""

from dataclasses import dataclass
from typing import NamedTuple, TypedDict


@dataclass(frozen=True)
class K:
    x: float


@dataclass(frozen=True)
class Pair:
    k: K
    n: int
    y: float


@dataclass(frozen=True)
class Opt:
    y: float | None
    z: float | str


@dataclass
class Ref:
    x: float


class Vec(NamedTuple):
    x: float
    n: int


class Point(TypedDict):
    x: float
    y: float | None


def frozen(n: float) -> None:
    k = K(n)
    print(k == k, k != k, k in [k], [k] == [k], (k, 1) == (k, 1), [k].count(k), [k, k].index(k))
    p = Pair(k, 1, n)
    print(p == p, p in [p], p == Pair(k, 2, n), Pair(K(1.0), 1, 0.0) == Pair(K(1.0), 1, 0.0))
    o = Opt(n, n)
    print(o == o, o in [o], o == Opt(None, n), o == Opt(1.0, "n"), Opt(None, "a") == Opt(None, "a"))
    d = {k: 1, K(2.0): 2, K(-0.0): 3}
    d[k] = 7
    print(len(d), d[k], d[K(2.0)], d[K(0.0)], K(3.0) in d, k in {k}, d)
    e = {p: "p", Pair(K(1.0), 1, 2.5): "q"}
    print(e[p], e[Pair(K(1.0), 1, 2.5)], Pair(K(1.0), 1, 0.5) in e)


def others(n: float) -> None:
    r = Ref(n)
    print(r == r, r in [r], Ref(n) == Ref(n), [r].count(Ref(n)))
    v = {Vec(n, 1): "v", Vec(0.5, 2): "w"}
    print(v[Vec(n, 1)], v[Vec(0.5, 2)], Vec(n, 2) in v)
    a: Point = {"x": n, "y": n}
    b: Point = {"x": n, "y": n}
    c: Point = {"x": n, "y": None}
    print(a == b, a == a, a == c, a != b)
    t: tuple[float, ...] = (n, 1.0)
    s = {t: 1}
    s[(n, 1.0)] = 2
    print(s, (n,) in s, (1.0, n) in s)


if __name__ == "__main__":
    nan = float("nan")
    frozen(nan)
    others(nan)
