# SPDX-License-Identifier: MIT
import bisect
import heapq
import math
import random
import statistics

from harness import run

DATA = [i * 7919 % 10007 for i in range(1000)]
SORTED = sorted(DATA)
FLOATS = [x * 0.5 for x in DATA]


def heap_push_pop(n: int) -> int:
    t = 0
    for _ in range(n):
        h: list[int] = []
        for x in DATA:
            heapq.heappush(h, x)
        while h:
            t += heapq.heappop(h)
    return t


def heap_tuples(n: int) -> int:
    t = 0
    for _ in range(n):
        h: list[tuple[int, str]] = []
        for x in DATA:
            heapq.heappush(h, (x, "k"))
        while h:
            t += heapq.heappop(h)[0]
    return t


def heapify(n: int) -> int:
    t = 0
    for _ in range(n):
        h = DATA[:]
        heapq.heapify(h)
        t += h[0]
    return t


def nlargest(n: int) -> int:
    t = 0
    for _ in range(n):
        t += sum(heapq.nlargest(10, DATA))
    return t


def merge(n: int) -> int:
    t = 0
    for _ in range(n):
        for x in heapq.merge(SORTED, SORTED, SORTED):
            t += x
    return t


def bisect_left(n: int) -> int:
    t = 0
    for i in range(n):
        t += bisect.bisect_left(SORTED, i * 31 % 10007)
    return t


def insort(n: int) -> int:
    t = 0
    for _ in range(n):
        a: list[int] = []
        for x in DATA:
            bisect.insort(a, x)
        t += a[0]
    return t


def math_calls(n: int) -> int:
    t = 0.0
    for i in range(n):
        x = i % 100 + 0.5
        t += math.sqrt(x) + math.sin(x) + math.floor(x) + math.log(x)
    return int(t)


def math_ints(n: int) -> int:
    t = 0
    for i in range(n):
        t += math.gcd(i * 12, 360) + math.isqrt(i)
    return t


def math_fsum(n: int) -> int:
    t = 0.0
    for _ in range(n):
        t += math.fsum(FLOATS)
    return int(t)


def math_comb(n: int) -> int:
    t = 0
    for i in range(n):
        t += math.comb(30, i % 30) % 97
    return t


def math_hypot_dist(n: int) -> int:
    t = 0.0
    p = (1.0, 2.0, 3.0)
    for i in range(n):
        t += math.hypot(i % 7, 4.0) + math.dist(p, (4.0, 5.0, i % 5 + 0.0))
    return int(t)


def math_prod(n: int) -> int:
    t = 0.0
    ds = [1.0 + x / 1e6 for x in range(1000)]
    for _ in range(n):
        t += math.prod(ds)
    return int(t)


def rand_random(n: int) -> int:
    r = random.Random(1)
    t = 0.0
    for _ in range(n):
        t += r.random()
    return int(t * 1000)


def rand_randint(n: int) -> int:
    random.seed(1)
    t = 0
    for _ in range(n):
        t += random.randint(1, 100)
    return t


def rand_choice(n: int) -> int:
    random.seed(1)
    t = 0
    for _ in range(n):
        t += random.choice(DATA)
    return t


def rand_shuffle(n: int) -> int:
    random.seed(1)
    a = DATA[:]
    for _ in range(n):
        random.shuffle(a)
    return a[0]


def rand_sample(n: int) -> int:
    random.seed(1)
    t = 0
    for _ in range(n):
        t += sum(random.sample(DATA, 50))
    return t


def rand_gauss(n: int) -> int:
    random.seed(1)
    t = 0.0
    for _ in range(n):
        t += random.gauss(0.0, 1.0) + random.uniform(1.0, 2.0)
    return int(t * 1000)


def rand_choices(n: int) -> int:
    random.seed(1)
    t = 0
    for _ in range(n):
        t += sum(random.choices([1, 2, 3], weights=[1, 2, 3], k=100))
    return t


def stat_mean(n: int) -> int:
    t = 0.0
    for _ in range(n):
        t += statistics.fmean(FLOATS) + statistics.median(FLOATS)
    return int(t)


def stat_stdev(n: int) -> int:
    t = 0.0
    for _ in range(n):
        t += statistics.stdev(FLOATS)
    return int(t)


run("heappush+heappop /item", heap_push_pop, 1000)
run("heap of tuples /item", heap_tuples, 1000)
run("heapify /item", heapify, 1000)
run("nlargest(10) /item", nlargest, 1000)
run("heapq.merge /item", merge, 3000)
run("bisect_left", bisect_left)
run("insort", insort, 1000)
run("math.sqrt/sin/floor/log", math_calls)
run("math.gcd+isqrt", math_ints)
run("math.fsum /item", math_fsum, 1000)
run("math.comb", math_comb)
run("math.hypot+dist", math_hypot_dist)
run("math.prod /item", math_prod, 1000)
run("random.random", rand_random)
run("random.randint", rand_randint)
run("random.choice", rand_choice)
run("random.shuffle /item", rand_shuffle, 1000)
run("random.sample(50)", rand_sample)
run("random.gauss+uniform", rand_gauss)
run("random.choices(100)", rand_choices)
run("statistics.fmean+median", stat_mean)
run("statistics.stdev /item", stat_stdev, 1000)
