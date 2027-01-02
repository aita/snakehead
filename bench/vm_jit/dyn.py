# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code for the register VM: nothing is annotated, so every value is an Any. Each part's
seconds go to stderr as `part NAME: S s`, its result to stdout."""
import sys
import time


def arith(n):
    i = 0
    s = 0
    x = 0.5
    while i < n:
        s = s + i % 7
        x = x * 0.5 + i
        i = i + 1
    return s + x


def dfib(n):
    if n < 2:
        return n
    return dfib(n - 1) + dfib(n - 2)


class Counter:
    def __init__(self, step):
        self.n = 0
        self.step = step

    def tick(self, k):
        self.n = self.n + self.step * k
        return self.n

    def get(self):
        return self.n


def dobjects(n):
    c = Counter(3)
    t = 0
    i = 0
    while i < n:
        c.tick(i % 5)
        t = t + c.get() % 3
        i = i + 1
    return t


def dlist(n):
    xs = []
    i = 0
    while i < n:
        xs.append(i * 2)
        i = i + 1
    t = 0
    i = 0
    while i < n:
        t = t + xs[i]
        xs[i] = t % 11
        i = i + 1
    for x in xs:
        t = t + x
    return t


def timed(name, t0):
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main():
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(arith(1000000 * k))
    timed("arith", t)
    t = time.perf_counter()
    print(dfib(24 + k))
    timed("dfib", t)
    t = time.perf_counter()
    print(dobjects(500000 * k))
    timed("dobjects", t)
    t = time.perf_counter()
    print(dlist(500000 * k))
    timed("dlist", t)


main()
