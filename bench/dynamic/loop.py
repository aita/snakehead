# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Int arithmetic on locals: s = (s + i * 3) % 1000003, n times."""
import sys
import time


def work(n):
    s = 0
    for i in range(n):
        s = (s + i * 3) % 1000003
    return s


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 2000000
    t = time.perf_counter()
    r = work(n)
    t = time.perf_counter() - t
    print(r)
    print(f"time: {t:.4f} s", file=sys.stderr)


main()
