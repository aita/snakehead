# snakehead: mode=python
"""One nan in containers of dynamic code is found where it was put, as CPython finds the same float
object (SPEC.md 4.3 rows 7 to 8a)."""
from dataclasses import dataclass
from functools import cache, lru_cache
from typing import NamedTuple


class Vec(NamedTuple):
    x: float
    y: int


@dataclass
class Box:
    w: float


calls: list[str] = []


@lru_cache(maxsize=2)
def half(x: float) -> float:
    calls.append("half")
    return x / 2.0


@cache
def pair(x: float, n: int) -> int:
    calls.append("pair")
    return n


def dicts(n):
    d = {1.0: 1}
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
    t = {(n, 1): "a"}
    t[n, 1] = "b"
    print(t, (n, 1) in t, (n, 2) in t)


def sets(n):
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


def lists(n):
    xs = [1.0, n, 2.0, n]
    print(n in xs, xs.index(n), xs.count(n), xs == [1.0, n, 2.0, n], xs != list(xs))
    xs.remove(n)
    print(xs, 3.0 in xs, 2.0 in xs, xs.count(2.0))
    ts = [(n, 1), (2.0, 2)]
    print((n, 1) in ts, ts.index((n, 1)), ts.count((n, 1)), (n, 2) in ts, ts == [(n, 1), (2.0, 2)])
    print((n, 1) == (n, 1), (n, 1) != (n, 1), ((n,), 1) == ((n,), 1), Vec(n, 1) == Vec(n, 1))
    v = (n, 1.0)
    print(n in v, v == (n, 1.0), v.index(n), v.count(n))
    os = [None, n]
    us = ["a", n]
    print(n in os, os == [None, n], n in us, us == ["a", n], None in os)
    print([[n]] == [[n]], [n, 1.0] < [n, 2.0], [n] <= [n], max([n, 1.0], [n, 2.0]))
    print(n == n, n != n, Box(n) == Box(n))


def main() -> None:
    n = float("nan")
    dicts(n)
    sets(n)
    lists(n)
    half(n)
    half(n)
    pair(n, 1)
    pair(n, 1)
    pair(n, 2)
    print(calls, half.cache_info(), pair.cache_info())
    print(hash(n) == hash(n), hash((n, 1)) == hash((n, 1)))


if __name__ == "__main__":
    main()
