# SPDX-License-Identifier: MIT
"""Lists with hints in the dynamic code of a program that loads modules (docs/design/loading.md, 14): microseconds for 1,000 items, the fastest of 15.
`shown` is a field of an object that the module is given.

    snakehead build --lib --vm called.py -o DIR/called.shbc    # or --lib --release
    snakehead run lists.py -- DIR                              # or: build --release lists.py, and the program with DIR
    python lists.py .
"""
import importlib
import sys
import time
from collections.abc import Callable
from typing import Any


class Grid:
    def __init__(self, n: int) -> None:
        self.cells: list[int] = [0] * n
        self.rows: list[list[float]] = [[0.5] * 30 for _ in range(30)]

    def step(self) -> int:
        t = 0
        for i in range(len(self.cells)):
            self.cells[i] = self.cells[i] + 1
            t += self.cells[i]
        return t

    def sums(self) -> float:
        t = 0.0
        for r in self.rows:
            for x in r:
                t += x
        return t


class Shown:
    def __init__(self, n: int) -> None:
        self.items: list[int] = list(range(n))

    def step(self) -> int:
        t = 0
        for x in self.items:
            t += x
        for i in range(len(self.items)):
            self.items[i] = i
        return t


grid = Grid(1000)
shown = Shown(1000)


def total(xs: list[int]) -> int:
    t = 0
    for x in xs:
        t += x
    return t


def index(xs: list[int], ys: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        t += xs[i] * ys[i]
    return t


def f_param() -> float:
    xs: list[int] = list(range(1000))
    return total(xs) + index(xs, xs)


def f_append() -> float:
    xs: list[int] = []
    for i in range(1000):
        xs.append(i)
    return len(xs)


def f_field() -> float:
    return grid.step()


def f_nested() -> float:
    return grid.sums()


def f_shown() -> float:
    return shown.step()


def f_dict() -> float:
    d: dict[int, list[str]] = {}
    for i in range(1000):
        d.setdefault(i % 50, []).append("a")
    return len(d)


def best(f: Callable[[], float]) -> float:
    b = 1e9
    for _ in range(15):
        t0 = time.perf_counter()
        for _ in range(60):
            f()
        b = min(b, time.perf_counter() - t0)
    return b / 60 * 1e6


def main() -> None:
    sys.path.insert(0, sys.argv[1])
    m: Any = importlib.import_module("called")
    m.f(1)
    m.h(shown)
    print(f"param {best(f_param):.2f}  append {best(f_append):.2f}  field {best(f_field):.2f}  nested {best(f_nested):.2f}  shown {best(f_shown):.2f}  dict {best(f_dict):.2f}  us")


main()
