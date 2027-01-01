# SPDX-License-Identifier: MIT
"""Single operations on the lists of an object that a loaded module was given (docs/design/loading.md, 14): microseconds for 1,000, the fastest of 15
(`append+pop`: 1,000 of each). Run as lists.py is.
"""
import importlib
import sys
import time
from collections.abc import Callable
from typing import Any


class Shown:
    def __init__(self, n: int) -> None:
        self.items: list[int] = list(range(n))
        self.names: list[str] = ["a"] * n
        self.fs: list[float] = [0.5] * n
        self.objs: list[Shown] = []
        self.total: int = 0

    def get(self, i: int) -> int:
        return self.items[i]

    def put(self, i: int, x: int) -> None:
        self.items[i] = x

    def add(self, x: int) -> None:
        self.items.append(x)

    def take(self) -> int:
        return self.items.pop()

    def size(self) -> int:
        return len(self.items)

    def bump(self) -> None:
        self.total += 1


shown = Shown(1000)
for _ in range(1000):
    shown.objs.append(shown)


def f_get() -> Any:
    t = 0
    for i in range(1000):
        t += shown.get(i)
    return t


def f_put() -> Any:
    for i in range(1000):
        shown.put(i, i)
    return 0


def f_add() -> Any:
    for i in range(1000):
        shown.add(i)
    for i in range(1000):
        shown.take()
    return 0


def f_size() -> Any:
    t = 0
    for i in range(1000):
        t += shown.size()
    return t


def f_calls() -> Any:
    for x in shown.items:
        shown.bump()
    return 0


def f_objs() -> Any:
    for o in shown.objs:
        o.bump()
    return 0


def f_strs() -> Any:
    t = 0
    for s in shown.names:
        if s == "b":
            t += 1
    return t


def f_dot() -> Any:
    u = 0.0
    for i in range(1000):
        u += shown.fs[i] * shown.items[i]
    return u


def best(f: Callable[[], Any]) -> float:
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
    m.h(shown)
    print(f"get {best(f_get):.2f}  put {best(f_put):.2f}  append+pop {best(f_add):.2f}  len {best(f_size):.2f}  calls {best(f_calls):.2f}  objs {best(f_objs):.2f}  strs {best(f_strs):.2f}  dot {best(f_dot):.2f} us")


main()
