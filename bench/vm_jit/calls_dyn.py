# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""calls.py without type hints."""
import sys
import time


def clamp(x, lo, hi):
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def smooth(n):
    v = 0.0
    for i in range(n):
        v = clamp(v * 0.75 + (i % 13) * 0.5 - 2.0, -1.0, 3.0)
    return v


class Lcg:
    def __init__(self, seed):
        self.state = seed

    def next(self):
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state

    def below(self, n):
        return self.next() // 65536 % n


def dice(n):
    r = Lcg(42)
    t = 0
    for _ in range(n):
        t += r.below(6) + r.below(6)
    return t


class Point:
    def __init__(self, x, y):
        self.x = x
        self.y = y

    def dist2(self, o):
        dx = self.x - o.x
        dy = self.y - o.y
        return dx * dx + dy * dy

    def move(self, dx, dy):
        self.x += dx
        self.y += dy


def nearest(n):
    ps = [Point(i * 0.5, 100.0 - i) for i in range(200)]
    q = Point(0.0, 0.0)
    t = 0.0
    for _ in range(n):
        best = 1e30
        for p in ps:
            d = q.dist2(p)
            if d < best:
                best = d
        t += best
        q.move(0.25, 0.125)
    return t


def step(x):
    return x // 2 if x % 2 == 0 else 3 * x + 1


def hail(n):
    t = 0
    for start in range(1, n):
        x = start
        while x != 1:
            x = step(x)
            t += 1
    return t


class Cell:
    def __init__(self, v):
        self.v = v
        self.n = 0

    def add(self, k):
        self.v = self.v + k
        self.n = self.n + 1

    def mean(self):
        return self.v / self.n


def tally(n):
    held = {"c": Cell(0), "d": Cell(5), "name": "tally"}
    c = held["c"]
    d = held["d"]
    m = 0.0
    for i in range(1, n):
        c.add(i % 10)
        d.add(3)
        m = m + c.mean() - d.mean()
    return m


def main():
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(smooth(300000 * k))
    print(f"part dsmooth: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(dice(200000 * k))
    print(f"part ddice: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(nearest(500 * k))
    print(f"part dnearest: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(hail(3000 * k))
    print(f"part dhail: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(tally(100000 * k))
    print(f"part dtally: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
