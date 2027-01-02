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
    r = 2000 if len(sys.argv) < 2 else int(sys.argv[1])
    ints: list[Any] = [i % 97 for i in range(n)]
    fl: list[Any] = [i * 0.5 for i in range(n)]
    st: list[Any] = ["ab" + str(i % 10) for i in range(n)]
    d: dict[str, Any] = {"k" + str(i): i for i in range(n)}
    ks = ["k" + str(i) for i in range(n)]
    run("sum_for i", n, r, sum_for, ints)
    run("sum_for f", n, r, sum_for, fl)
    run("sum_index i", n, r, sum_index, ints)
    run("sum_index f", n, r, sum_index, fl)
    run("poly i", n, r, poly, ints)
    run("poly f", n, r, poly, fl)
    run("dot i", n, r, dot, ints, ints)
    run("dot f", n, r, dot, fl, fl)
    run("count_less i", n, r, count_less, ints, 50)
    run("biggest f", n, r, biggest, fl)
    run("store i", n, r, store, ints)
    run("prefix i", n, r, prefix, ints)
    run("fill i", n, r, fill, n)
    run("same s", n, r, same, st, "ab3")
    run("sum() i", n, r, sum, ints)
    run("sum() f", n, r, sum, fl)
    run("max() i", n, r, max, ints)
    run("dict_sum", n, r // 10, dict_sum, d)
    run("dict_add", n, r // 10, dict_add, d, ks)
    print(sum_for(ints), sum_for(fl), poly(ints), dot(fl, fl))


main()
