"""A nan in containers, as the interpreter the proofs are about takes it (SPEC.md 4.3 rows 7 to 8a): the same nan as a
key, an element and an item, in a tuple, a NamedTuple and a list; a dataclass's field compares by ==,
but for one held by value."""
from dataclasses import dataclass
from typing import NamedTuple, TypedDict


class Vec(NamedTuple):
    x: float
    y: int


class Never:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        print("asked", self.x, end="; ")
        return False


class Pair(NamedTuple):
    v: Never
    w: float


@dataclass
class Box:
    w: float


class T(TypedDict):
    x: float


@dataclass(frozen=True)
class K:
    x: float


@dataclass(frozen=True)
class P:
    k: K
    n: int


@dataclass(order=True)
class Ordered:
    w: float
    n: int


def dicts(n: float) -> None:
    d: dict[float, int] = {1.0: 1}
    d[n] = 2
    d[n] += 5
    print(d, len(d), d[n], d.get(n), n in d, d.setdefault(n, 9))
    print({n: 1, 2.0: 3} == {2.0: 3, n: 1}, {1: n} == {1: n}, {1: (n, 2)} == {1: (n, 2)})
    print(d.pop(n), len(d), d.get(n, -1))
    try:
        print(d[n])
    except KeyError as e:
        print("KeyError", e)
    d[n] = 4
    del d[n]
    print(d, n in d.keys(), (n, 1) in d.items(), n in {1: n}.values())
    t: dict[tuple[float, int], str] = {(n, 1): "a"}
    t[n, 1] = "b"
    print(t, (n, 1) in t, (n, 2) in t)


def sets(n: float) -> None:
    s = {n, 1.0}
    s.add(n)
    print(len(s), n in s, s == {1.0, n}, s & {n}, len(s | {n, 3.0}), len({n, n}))
    s.remove(n)
    s.discard(n)
    print(s, n in s, len(frozenset([n, n, 1.0])), n in frozenset([n]))
    try:
        s.remove(n)
    except KeyError as e:
        print("KeyError", e)


def lists(n: float) -> None:
    xs = [1.0, n, 2.0, n]
    print(n in xs, xs.index(n), xs.count(n), xs == [1.0, n, 2.0, n], xs != list(xs))
    xs.remove(n)
    print(xs, 3.0 in xs, 2.0 in xs, xs.count(2.0))
    ts = [(n, 1), (2.0, 2)]
    print((n, 1) in ts, ts.index((n, 1)), ts.count((n, 1)), (n, 2) in ts, ts == [(n, 1), (2.0, 2)])
    print((n, 1) == (n, 1), (n, 1) != (n, 1), ((n,), 1) == ((n,), 1), Vec(n, 1) == Vec(n, 1))
    v: tuple[float, ...] = (n, 1.0)
    print(n in v, v == (n, 1.0), v.index(n), v.count(n))
    os: list[float | None] = [None, n]
    us: list[float | str] = ["a", n]
    print(n in os, os == [None, n], n in us, us == ["a", n], None in os)
    print([[n]] == [[n]], [n, 1.0] < [n, 2.0], [n] <= [n], max([n, 1.0], [n, 2.0]))
    print(n == n, n != n, Box(n) == Box(n))


def own(n: float) -> None:
    a = Never(1)
    print(Pair(a, n) == Pair(a, n), Pair(a, n) == Pair(Never(2), n), [Pair(a, n)] == [Pair(a, n)])
    print([(a, n)] == [(a, n)], {"k": (a, n)} == {"k": (a, n)}, (a, 1.0) == (a, n))
    b = Box(n)
    print(b == b, b != b, b in [b], Box(n) in [b], [b] == [b])
    o = Ordered(n, 1)
    print(o == o, o <= o, o >= o, o < o, o > o)
    print(Ordered(1.0, 1) == Ordered(1.0, 1), Ordered(1.0, 1) < Ordered(1.0, 2))


def order(n: float) -> None:
    xs, ys = [n, 1.0], [n, 2.0]
    print(xs < ys, xs <= ys, xs >= ys, xs > ys, [n] <= [n], [n] < [n], [xs, ys] == [[n, 1.0], [n, 2.0]])
    print(sorted([[n, 2.0], [n, 1.0]]), min([ys, xs]), max([xs, ys]), [(n, 1)] <= [(n, 1)])
    print((n, 1) < (n, 2), (n, 1) <= (n, 1), (n, 1) > (n, 0), Vec(n, 1) < Vec(n, 2), ((n,), 1) <= ((n,), 1))
    print(sorted([(n, 2), (n, 1)]), min([(n, 2), (n, 1)]), (n, 1.0) < (1.0, n))


def values(n: float) -> None:
    # of a dataclass held by value (K(n) == K(n) of two is where Snakehead differs: docs/differences.md)
    k = K(n)
    print(k == k, k != k, k in [k], [k].count(k), {k: 1}.get(k), k in {k}, (k, 1) == (k, 1), P(k, 1) == P(k, 2))
    p: T = {"x": n}
    q: T = {"x": n}
    print(p == q, p != q)


def main() -> None:
    n = float("nan")
    dicts(n)
    sets(n)
    lists(n)
    own(n)
    order(n)
    values(n)
    print(hash(n) == hash(n), hash((n, 1)) == hash((n, 1)))


main()
