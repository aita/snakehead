# SPDX-License-Identifier: MIT
"""Which functions count their depth (SPEC.md 4.3, Effects.find_uncounted): one that no recursion
is above or below counts nothing. Everything else counts, so a RecursionError comes at the same
depth as when every function counts: also where the last activation is a helper's that calls
nothing, and where the calls back go through code the call graph has no edge for (a sort's key,
a Protocol's method, a container's __eq__, a function value)."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from typing import Protocol

reached = 0


# -- called from a recursion: counts

def leaf(n: int) -> int:
    global reached
    reached = n
    return n


def down(n: int) -> int:
    leaf(n)
    return down(n + 1) + 1


def last_is_leaf(n: int, limit: int) -> int:
    if n == limit:
        return leaf(-n)
    return last_is_leaf(n + 1, limit) + 1


# -- calls a recursion: counts

def above(n: int) -> int:
    return down(n)


# -- neither: nothing to count

@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def __add__(self, o: Vec) -> Vec:
        return Vec(self.x + o.x, self.y + o.y)

    def scale(self, s: float) -> Vec:
        return Vec(self.x * s, self.y * s)


def pair(a: str, b: str) -> list[str]:
    return [a + "!", b + "?"]


def joined(a: list[str], b: list[str]) -> str:
    return "".join(a) + "".join(b)


def chain(i: int) -> str:
    # each call allocates, and the lists of the first are held while the second runs
    return joined(pair(str(i), "a"), pair("b", str(i + 1)))


# -- back through the runtime

def order(n: int) -> int:
    global reached
    reached = n
    return sorted([n, n + 1], key=lambda k: order(k + 1))[0]


class Same:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Same) and found(self.n + 1)

    def __hash__(self) -> int:
        return 0


def found(n: int) -> bool:
    return Same(n) in [Same(n + 1)]


class Step(Protocol):
    def step(self, n: int) -> int: ...


class Again:
    def step(self, n: int) -> int:
        return run(self, n + 1)


def run(s: Step, n: int) -> int:
    return s.step(n) + 1


def twice(f: Callable[[int], int], n: int) -> int:
    return f(n) + 1


def by_value(n: int) -> int:
    return twice(by_value, n + 1)


def by_map(n: int) -> int:
    return sum(map(by_map, [n + 1]))


def caught(name: str, f: Callable[[], object]) -> None:
    try:
        f()
        print(name, "returned")
    except RecursionError:
        print(name, "RecursionError")


def deepest() -> int:
    # the largest depth at which the leaf still runs
    n = 0
    try:
        while True:
            last_is_leaf(0, n)
            n += 1
    except RecursionError:
        return n


def main() -> None:
    caught("down", lambda: down(0))
    caught("above", lambda: above(0))
    a = deepest()
    print("leaf", a == deepest(), a > 100)
    v = Vec(0.0, 0.0)
    for i in range(1000):
        v = (v + Vec(1.0, 2.0)).scale(0.5)
    print(round(v.x, 6), round(v.y, 6))
    print([chain(i) for i in range(5)])
    caught("order", lambda: order(0))
    caught("found", lambda: found(0))
    caught("run", lambda: run(Again(), 0))
    caught("by_value", lambda: by_value(0))
    caught("by_map", lambda: by_map(0))


if __name__ == "__main__":
    main()
