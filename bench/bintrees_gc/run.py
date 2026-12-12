# SPDX-License-Identifier: MIT
"""The driver under CPython (bintrees_run.cpp is the compiled one): the same calls and output;
CPython's own collector runs as it likes.

    python run.py [max_depth]
"""
import sys
import time

from bintrees import check, make, one


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    min_depth = 4
    max_depth = max(min_depth + 2, n)
    start = time.perf_counter()
    stretch = max_depth + 1
    print(f"stretch tree of depth {stretch}\t check: {one(stretch)}")
    long_lived = make(max_depth)
    d = min_depth
    while d <= max_depth:
        iters = 1 << (max_depth - d + min_depth)
        total = 0
        for _ in range(iters):
            total += one(d)
        print(f"{iters}\t trees of depth {d}\t check: {total}")
        d += 2
    print(f"long lived tree of depth {max_depth}\t check: {check(long_lived)}")
    print(f"time: {time.perf_counter() - start:.4f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
