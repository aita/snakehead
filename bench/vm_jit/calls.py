# SPDX-License-Identifier: MIT
"""Loops that call small functions and methods, for the optimising tier (docs/design/opt-jit.md)."""
import sys
import time


def clamp(x: float, lo: float, hi: float) -> float:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def smooth(n: int) -> float:
    v = 0.0
    for i in range(n):
        v = clamp(v * 0.75 + (i % 13) * 0.5 - 2.0, -1.0, 3.0)
    return v


class Lcg:
    def __init__(self, seed: int) -> None:
        self.state = seed

    def next(self) -> int:
        self.state = (self.state * 1103515245 + 12345) % 2147483648
        return self.state

    def below(self, n: int) -> int:
        return self.next() // 65536 % n


def dice(n: int) -> int:
    r = Lcg(42)
    t = 0
    for _ in range(n):
        t += r.below(6) + r.below(6)
    return t


class Point:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

    def dist2(self, o: "Point") -> float:
        dx = self.x - o.x
        dy = self.y - o.y
        return dx * dx + dy * dy

    def move(self, dx: float, dy: float) -> None:
        self.x += dx
        self.y += dy


def nearest(n: int) -> float:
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


def step(x: int) -> int:
    return x // 2 if x % 2 == 0 else 3 * x + 1


def hail(n: int) -> int:
    t = 0
    for start in range(1, n):
        x = start
        while x != 1:
            x = step(x)
            t += 1
    return t


class Cell:
    def __init__(self, v: int) -> None:
        self.v = v
        self.n = 0

    def add(self, k: int) -> None:
        self.v = self.v + k
        self.n = self.n + 1

    def mean(self) -> float:
        return self.v / self.n


def tally(n: int) -> float:
    held = {"c": Cell(0), "d": Cell(5)}
    c = held["c"]
    d = held["d"]
    m = 0.0
    for i in range(1, n):
        c.add(i % 10)
        d.add(3)
        m = m + c.mean() - d.mean()
    return m


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(smooth(300000 * k))
    print(f"part smooth: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(dice(200000 * k))
    print(f"part dice: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(nearest(500 * k))
    print(f"part nearest: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(hail(3000 * k))
    print(f"part hail: {time.perf_counter() - t:.4f} s", file=sys.stderr)
    t = time.perf_counter()
    print(tally(100000 * k))
    print(f"part tally: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
