# SPDX-License-Identifier: MIT
# snakehead: mode=python
import sys
import time
from typing import Any


def sum_for(xs: list[Any]):
    t = 0
    for x in xs:
        t += x
    return t


def sum_index(xs: list[Any]):
    t = 0
    for i in range(len(xs)):
        t += xs[i]
    return t


def poly(xs: list[Any]):
    t = 0
    for x in xs:
        t += (x * x + 3 * x) % 7
    return t


def dot(xs: list[Any], ys: list[Any]):
    t = 0
    for i in range(len(xs)):
        t += xs[i] * ys[i]
    return t


def count_less(xs: list[Any], k):
    n = 0
    for x in xs:
        if x < k:
            n += 1
    return n


def biggest(xs: list[Any]):
    m = xs[0]
    for x in xs:
        if x > m:
            m = x
    return m


def store(xs: list[Any]):
    for i in range(len(xs)):
        xs[i] = xs[i] + 1


def prefix(xs: list[Any]):
    for i in range(1, len(xs)):
        xs[i] = (xs[i] + xs[i - 1]) % 1000


def fill(n):
    xs: list[Any] = []
    for i in range(n):
        xs.append(i)
    return xs


def same(xs: list[Any], s):
    n = 0
    for x in xs:
        if x == s:
            n += 1
    return n


def dict_sum(d: dict[str, Any]):
    t = 0
    for k in d:
        t += d[k]
    return t


def dict_add(d: dict[str, Any], ks: list[str]):
    for k in ks:
        d[k] = d[k] + 1


def run(name, n, rounds, f, *a):
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(rounds):
            f(*a)
        best = min(best, time.perf_counter() - t0)
    print(f"{name:14} {best / rounds / n * 1e9:8.3f}")


def main():
    n = 1000
    r = 2000
    near_f: list[Any] = [i % 97 for i in range(n - 1)] + [0.5]
    near_i: list[Any] = [i * 0.5 for i in range(n - 1)] + [1]
    big: list[Any] = [i % 97 for i in range(n - 1)] + [2 ** 80]
    alt: list[Any] = [i if i % 2 else i * 0.5 for i in range(n)]
    three: list[Any] = [1, 2, 3]
    one: list[Any] = [1.5]
    run("ints, 1 float", n, r, sum_for, near_f)
    run("floats, 1 int", n, r, sum_for, near_i)
    run("ints, 1 big", n, r, sum_for, big)
    run("alternating", n, r, sum_for, alt)
    run("3 ints (call)", 1, r * 100, sum_for, three)
    run("1 float (call)", 1, r * 100, sum_for, one)


main()
