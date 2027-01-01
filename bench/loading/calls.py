# SPDX-License-Identifier: MIT
"""What a call of a loaded module's function costs from typed code, and its parts: ns an iteration, the fastest of 9 loops.

    snakehead build --lib --release called.py -o DIR/      # or: build --lib --vm called.py -o DIR/called.shbc
    snakehead run calls.py -- DIR                          # or: build --release calls.py, and the program with DIR
    python calls.py .
"""
import importlib
import sys
import time
from typing import Any
from collections.abc import Callable


def empty(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        t += i + 1
    return t


def call(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        t += m.f(i)
    return t


def value(m: Any, n: int) -> int:
    g: Any = m.f
    t = 0
    for i in range(n):
        t += g(i)
    return t


def read(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        g: Any = m.f
        if g is None:
            t += 1
    return t


def two(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        t += m.g(i, t)
    return t


def text(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        r: Any = m.h("a")
        if i == n:
            t += len(str(r))
    return t


def keyword(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        t += m.k(i, b=1)
    return t


def best(f: Callable[[Any, int], int], m: Any, n: int) -> float:
    b = 1e9
    for _ in range(9):
        t0 = time.perf_counter()
        f(m, n)
        b = min(b, time.perf_counter() - t0)
    return b / n * 1e9


def main() -> None:
    sys.path.insert(0, sys.argv[1])
    m: Any = importlib.import_module("called")
    n = 300000
    print(f"empty {best(empty, m, n):.1f}  m.f(i) {best(call, m, n):.1f}  g(i) {best(value, m, n):.1f}  m.f {best(read, m, n):.1f}  m.g(i, t) {best(two, m, n):.1f}  m.h('a') {best(text, m, n):.1f}  m.k(i, b=1) {best(keyword, m, n):.1f}")


main()
