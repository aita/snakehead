# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Float arithmetic on locals: x = x * 1.0000001 + 0.25 / (i + 1), n times."""
import sys
import time


def work(n):
    x = 1.0
    for i in range(n):
        x = x * 1.0000001 + 0.25 / (i + 1)
    return x


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 2000000
    t = time.perf_counter()
    r = work(n)
    t = time.perf_counter() - t
    print(r)
    print(f"time: {t:.4f} s", file=sys.stderr)


main()
