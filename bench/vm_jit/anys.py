# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Loops of dynamic code whose types no inference finds: each function is called with ints and with floats, or reads a
list of both. Each part's seconds go to stderr as `part NAME: S s`, its result to stdout."""
import sys
import time


def poly(n, x, k):
    s = x
    i = 0
    while i < n:
        s = s + k * 2
        if s > 1000:
            s = s - 1000
        i = i + 1
    return s


def collatz(a, n):
    steps = 0
    while a < n:
        b = a
        while b > 1:
            if b % 2 == 0:
                b = b // 2
            else:
                b = b * 3 + 1
            steps = steps + 1
        a = a + 1
    return steps


def total(xs, n, s):
    for _ in range(n):
        i = 0
        while i < len(xs):
            s = s + xs[i]
            i = i + 1
    return s


def mandel(w, h, top, limit):
    count = 0
    y = 0
    while y < h:
        x = 0
        while x < w:
            cr = x * 3.0 / w - top
            ci = y * 2.0 / h - 1
            zr = 0
            zi = 0
            n = 0
            while n < limit and zr * zr + zi * zi < 4:
                t = zr * zr - zi * zi + cr
                zi = zr * zi * 2 + ci
                zr = t
                n = n + 1
            count = count + n
            x = x + 1
        y = y + 1
    return count


def turns(n, x):
    # an int that becomes a float half way
    i = 0
    s = x
    while i < n:
        if i * 2 == n:
            s = s + 0.5
        s = s + i
        i = i + 1
    return s


def timed(name, t0):
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main():
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(poly(300000 * k, 1, 7))
    timed("poly_int", t)
    t = time.perf_counter()
    print(poly(300000 * k, 0.5, 7))
    timed("poly_float", t)
    print(poly(10, 1.5, 0.5), collatz(1.0, 3))
    t = time.perf_counter()
    print(collatz(1, 5000 * k))
    timed("collatz", t)
    t = time.perf_counter()
    print(total([j if j % 3 != 0 else j * 0.5 for j in range(1000)], 300 * k, 0))
    timed("total_mixed", t)
    t = time.perf_counter()
    print(total([j for j in range(1000)], 300 * k, 0))
    timed("total_int", t)
    print(total([0.5, 1], 1, 0.5), total(["a", "b"], 1, ""))
    t = time.perf_counter()
    print(mandel(40 * k, 40, 2.0, 100), mandel(4, 4.0, 2, 9))
    timed("mandel", t)
    t = time.perf_counter()
    print(turns(300000 * k, 0), turns(8.0, 0.5))
    timed("turns", t)


main()
