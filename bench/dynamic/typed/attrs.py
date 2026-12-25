# SPDX-License-Identifier: MIT
"""A method call and four field accesses: p.step(i & 3), n times."""
import sys
import time


class Point:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def step(self, d: int) -> None:
        self.x = self.x + d
        self.y = self.y + self.x


def work(n: int) -> int:
    p = Point(0, 0)
    for i in range(n):
        p.step(i & 3)
    return p.x + p.y


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 1000000
    t = time.perf_counter()
    r = work(n)
    t = time.perf_counter() - t
    print(r)
    print(f"time: {t:.4f} s", file=sys.stderr)


main()
