# SPDX-License-Identifier: MIT
"""Typed code whose hot instructions have no stencil or leave theirs: generators, closures, strs,
exceptions, big integers. What the JIT costs where it cannot help."""
import sys
import time
from collections.abc import Callable, Iterator


def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def generators(n: int) -> int:
    t = 0
    for x in count(n):
        t += x
    return t


def adder(k: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + k
    return add


def closures(n: int) -> int:
    f = adder(3)
    t = 0
    for i in range(n):
        t += f(i)
    return t


def strings(n: int) -> int:
    t = 0
    for i in range(n):
        s = str(i)
        t += len(s + "x")
    return t


def exceptions(n: int) -> int:
    t = 0
    xs = [1, 2, 3]
    for i in range(n):
        try:
            t += xs[i % 4]
        except IndexError:
            t -= 1
    return t


def big(n: int) -> int:
    a = 1 << 70
    for i in range(n):
        a = a + i
    return a % 1000007


def timed(name: str, t0: float) -> None:
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(generators(500000 * k))
    timed("generators", t)
    t = time.perf_counter()
    print(closures(500000 * k))
    timed("closures", t)
    t = time.perf_counter()
    print(strings(200000 * k))
    timed("strings", t)
    t = time.perf_counter()
    print(exceptions(100000 * k))
    timed("exceptions", t)
    t = time.perf_counter()
    print(big(500000 * k))
    timed("big", t)


if __name__ == "__main__":
    main()
