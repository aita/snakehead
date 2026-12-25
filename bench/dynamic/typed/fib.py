# SPDX-License-Identifier: MIT
"""Calls: fib(n), two calls and three operations on ints each."""
import sys
import time


def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


def work(n: int) -> int:
    return fib(n)


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 27
    t = time.perf_counter()
    r = work(n)
    t = time.perf_counter() - t
    print(r)
    print(f"time: {t:.4f} s", file=sys.stderr)


main()
