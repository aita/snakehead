# SPDX-License-Identifier: MIT
"""Ints where a parameter is an Iterable[float] or a Sequence[float], which mypy takes: read as floats, and what was given stays as it is."""
import statistics
from collections.abc import Iterable, Mapping, Sequence


def total(a: Iterable[float]) -> float:
    t = 0.0
    for x in a:
        t += x
    return t


def first(a: Sequence[float], n: int = 0) -> float:
    return a[n] / 2


def maybe(a: Sequence[float] | None = None) -> int:
    return -1 if a is None else len(a)


def kept(a: Sequence[float]) -> list[float]:
    found = list(a)
    found.append(0.5)
    return found


def two(a: Iterable[float], b: Sequence[float]) -> float:
    return total(a) + total(b) + 0.5


class Plot:
    def top(self, ys: Sequence[float]) -> float:
        return max(ys) + 0.5

    def scaled(self, xs: Iterable[float], by: float) -> list[float]:
        return [x * by + 0.5 for x in xs]


def more(ns: list[int]) -> list[int]:
    print("more")
    ns.append(len(ns))
    return ns


xs = [1, 2, 3]
print(total(xs), first(xs), first(xs, n=2), first(a=xs), maybe(xs), maybe())
ys = kept(xs)
print(len(ys), ys[3], xs, sum(ys, 0.0))
t = (1, 2)
print(total(t), first(t), maybe(t), total((1, 2.5)))
many: tuple[int, ...] = (4, 5)
print(total(many), two(xs, many), two([0.5], xs), two(xs, [1, 2]))
print(Plot().top(xs), Plot().scaled(xs, 0.5), Plot().scaled(t, 1.5))
print(total(more(xs)), xs)
bs = [True, False]
print(total(bs), bs, statistics.fmean(xs), statistics.fmean(bs))
empty: list[int] = []
print(total(empty), maybe(empty))
