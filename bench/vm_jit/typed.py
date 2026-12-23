# SPDX-License-Identifier: MIT
"""Typed code for the register VM: calls, integer and float loops, lists, objects and dicts, each
part timed by itself (its seconds on stderr as `part NAME: S s`, its result on stdout)."""
import sys
import time


def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


def float_loop(n: int) -> float:
    x = 0.0
    for i in range(n):
        x = x * 0.5 + 1.25
        if x > 100.0:
            x = x - 100.0
    return x


def int_loop(n: int) -> int:
    a = 1
    s = 0
    i = 0
    while i < n:
        a = (a * 1103515245 + 12345) % 2147483648
        if a & 1024 == 0:
            s += a & 255
        else:
            s -= 1
        i += 1
    return s


def sieve(n: int) -> int:
    flags = [True] * (n + 1)
    flags[0] = False
    flags[1] = False
    i = 2
    while i * i <= n:
        if flags[i]:
            j = i * i
            while j <= n:
                flags[j] = False
                j += i
        i += 1
    count = 0
    for f in flags:
        if f:
            count += 1
    return count


def matmul(n: int) -> float:
    a = [[float(i * j % 7) for j in range(n)] for i in range(n)]
    b = [[float((i + j) % 5) for j in range(n)] for i in range(n)]
    c = [[0.0 for _ in range(n)] for _ in range(n)]
    for i in range(n):
        for j in range(n):
            s = 0.0
            for k in range(n):
                s += a[i][k] * b[k][j]
            c[i][j] = s
    t = 0.0
    for row in c:
        for x in row:
            t += x
    return t


def words(n: int) -> int:
    names = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta"]
    counts: dict[str, int] = {}
    for i in range(n):
        w = names[i % 7]
        if w in counts:
            counts[w] += 1
        else:
            counts[w] = 1
    total = 0
    for k in counts:
        total += counts[k] * len(k)
    return total


class Vec:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y

    def add(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def dot(self, o: "Vec") -> float:
        return self.x * o.x + self.y * o.y


def objects(n: int) -> float:
    p = Vec(0.0, 0.0)
    v = Vec(0.5, 0.25)
    t = 0.0
    for i in range(n):
        p = p.add(v)
        t += p.dot(v)
    return t


def timed(name: str, t0: float) -> None:
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(fib(27 + k))
    timed("fib", t)
    t = time.perf_counter()
    print(float_loop(3000000 * k))
    timed("float_loop", t)
    t = time.perf_counter()
    print(int_loop(1500000 * k))
    timed("int_loop", t)
    t = time.perf_counter()
    print(sieve(2000000 * k))
    timed("sieve", t)
    t = time.perf_counter()
    print(matmul(100 * k))
    timed("matmul", t)
    t = time.perf_counter()
    print(words(500000 * k))
    timed("words", t)
    t = time.perf_counter()
    print(objects(500000 * k))
    timed("objects", t)


if __name__ == "__main__":
    main()
