# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""loops.py without type hints."""
import sys
import time


def mandel(n):
    inside = 0
    for py in range(n):
        ci = 2.0 * py / n - 1.0
        for px in range(n):
            cr = 3.0 * px / n - 2.0
            zr = 0.0
            zi = 0.0
            k = 0
            while k < 50:
                rr = zr * zr
                ii = zi * zi
                if rr + ii > 4.0:
                    break
                zi = 2.0 * zr * zi + ci
                zr = rr - ii + cr
                k += 1
            if k == 50:
                inside += 1
    return inside


def sor(n):
    g = [[float((i * j) % 11) for j in range(n)] for i in range(n)]
    for _ in range(10):
        for i in range(1, n - 1):
            up = g[i - 1]
            row = g[i]
            down = g[i + 1]
            for j in range(1, n - 1):
                row[j] = 0.3125 * (up[j] + down[j] + row[j - 1] + row[j + 1]) - 0.25 * row[j]
    return g[n // 2][n // 2]


def dot(n):
    xs = [i * 0.5 for i in range(1000)]
    ys = [1000.0 - i for i in range(1000)]
    t = 0.0
    for _ in range(n):
        for i in range(1000):
            t += xs[i] * ys[i]
    return t


def collatz(n):
    best = 0
    for start in range(1, n):
        x = start
        steps = 0
        while x != 1:
            if x % 2 == 0:
                x = x // 2
            else:
                x = 3 * x + 1
            steps += 1
        if steps > best:
            best = steps
    return best


def bubble(n):
    xs = [(i * 7919) % 1009 for i in range(n)]
    swaps = 0
    for end in range(n - 1, 0, -1):
        for i in range(end):
            a = xs[i]
            b = xs[i + 1]
            if a > b:
                xs[i] = b
                xs[i + 1] = a
                swaps += 1
    return swaps


def items(n):   # (nobody knows what the lists hold but the run)
    data = {"xs": [i * 0.5 for i in range(1000)], "ys": [i % 10 for i in range(1000)], "name": "items"}
    xs = data["xs"]
    ys = data["ys"]
    t = 0.0
    for _ in range(n):
        i = 0
        while i < 1000:
            t = t + xs[i] * ys[i]
            xs[i] = xs[i] + 0.25
            i = i + 1
    return t


def main():
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    for name, f, n in [("mandel", mandel, 60), ("sor", sor, 80), ("dot", dot, 100), ("collatz", collatz, 2000), ("bubble", bubble, 300), ("items", items, 100)]:
        t = time.perf_counter()
        print(f(n * k))
        print(f"part d{name}: {time.perf_counter() - t:.4f} s", file=sys.stderr)


main()
