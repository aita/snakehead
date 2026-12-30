# SPDX-License-Identifier: MIT
import functools
import itertools

from harness import run

DATA = list(range(1000))


def chain(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in itertools.chain(DATA, DATA):
            t += x
    return t


def islice(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in itertools.islice(DATA, 10, 1000, 2):
            t += x
    return t


def product(n: int) -> int:
    t = 0
    a = list(range(30))
    for _ in range(n):
        for x, y in itertools.product(a, a):
            t += x * y
    return t


def permutations(n: int) -> int:
    t = 0
    for _ in range(n):
        for p in itertools.permutations([1, 2, 3, 4, 5, 6]):
            t += p[0]
    return t


def combinations(n: int) -> int:
    t = 0
    a = list(range(12))
    for _ in range(n):
        for p in itertools.combinations(a, 4):
            t += p[3]
    return t


def groupby(n: int) -> int:
    t = 0
    for _ in range(n):
        for k, g in itertools.groupby(DATA, key=lambda x: x // 10):
            t += k * len(list(g))
    return t


def accumulate(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in itertools.accumulate(DATA):
            t += x
    return t


def count_takewhile(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in itertools.takewhile(lambda v: v < 1000, itertools.count()):
            t += x
    return t


def pairwise(n: int) -> int:
    t = 0
    for _ in range(n):
        for a, b in itertools.pairwise(DATA):
            t += b - a
    return t


def repeat_cycle(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in itertools.islice(itertools.cycle([1, 2, 3]), 1000):
            t += x
    return t


def reduce(n: int) -> int:
    t = 0
    for _ in range(n):
        t += functools.reduce(lambda a, b: a + b, DATA)
    return t


@functools.lru_cache(maxsize=128)
def cached(x: int) -> int:
    return x * 2


@functools.cache
def fib(x: int) -> int:
    return x if x < 2 else fib(x - 1) + fib(x - 2)


def lru_hit(n: int) -> int:
    t = 0
    for i in range(n):
        t += cached(i % 100)
    return t


def lru_miss(n: int) -> int:
    t = 0
    for i in range(n):
        t += cached(i % 1000 + 1000)
    return t


def cache_fib(n: int) -> int:
    t = 0
    for i in range(n):
        t += fib(i % 60)
    return t


run("chain /item", chain, 2000)
run("islice /item", islice, 495)
run("product /item", product, 900)
run("permutations /item", permutations, 720)
run("combinations /item", combinations, 495)
run("groupby /item", groupby, 1000)
run("accumulate /item", accumulate, 1000)
run("takewhile+count /item", count_takewhile, 1000)
run("pairwise /item", pairwise, 1000)
run("cycle+islice /item", repeat_cycle, 1000)
run("reduce /item", reduce, 1000)
run("lru_cache hit", lru_hit)
run("lru_cache miss", lru_miss)
run("cache fib", cache_fib)
