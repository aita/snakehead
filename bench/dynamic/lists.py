# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Indexing: a[i] = a[i] + k over a list of 1000 ints, n times."""
import sys
import time


def work(n):
    a = [i for i in range(1000)]
    for k in range(n):
        for i in range(1000):
            a[i] = a[i] + k
    return a[0] + a[999]


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    t = time.perf_counter()
    r = work(n)
    t = time.perf_counter() - t
    print(r)
    print(f"time: {t:.4f} s", file=sys.stderr)


main()
