# SPDX-License-Identifier: MIT
import time


def private():
    xs = [i % 97 for i in range(1000)]
    best = 1e9
    t = 0
    for _ in range(9):
        t0 = time.perf_counter()
        for _ in range(300):
            t = 0
            for i in range(len(xs)):
                x = xs[i]
                t += (x * x + 3 * x) % 7
        best = min(best, time.perf_counter() - t0)
    return "%.2f %d" % (best / 300000 * 1e9, t)


def private_for():
    xs = [i % 97 for i in range(1000)]
    best = 1e9
    t = 0
    for _ in range(9):
        t0 = time.perf_counter()
        for _ in range(300):
            t = 0
            for x in xs:
                t += x
        best = min(best, time.perf_counter() - t0)
    return "%.2f %d" % (best / 300000 * 1e9, t)
