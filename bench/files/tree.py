# SPDX-License-Identifier: MIT
"""os and os.path against CPython: python bench/files/tree.py, or snakehead run --release of it.

Makes 100 directories of 100 small files in the current directory (removed after), then times, in
seconds: making them, walking them, scandir() with a stat() of each, os.path's functions on each
name, and removing them.
"""

import os
import time

ROOT = "bench_tree.tmp"
DIRS = 100
FILES = 100


def make() -> int:
    for d in range(DIRS):
        path = os.path.join(ROOT, f"dir{d}")
        os.makedirs(path)
        for f in range(FILES):
            with open(os.path.join(path, f"file{f}.txt"), "wb") as out:
                out.write(b"x")
    return DIRS * FILES


def walk() -> int:
    n = 0
    for _ in range(20):
        for _top, _dirs, files in os.walk(ROOT):
            n += len(files)
    return n


def sizes() -> int:
    n = 0
    for _ in range(5):
        for d in os.listdir(ROOT):
            for e in os.scandir(os.path.join(ROOT, d)):
                n += e.stat().st_size
    return n


def names() -> int:
    n = 0
    for _ in range(20):
        for d in range(DIRS):
            for f in range(FILES):
                path = os.path.join(ROOT, f"dir{d}", f"file{f}.txt")
                n += len(os.path.basename(path)) + len(os.path.splitext(path)[1]) + len(os.path.normpath(path))
    return n


def remove() -> int:
    n = 0
    for top, _dirs, files in os.walk(ROOT, topdown=False):
        for f in files:
            os.remove(os.path.join(top, f))
            n += 1
        os.rmdir(top)
    return n


def main() -> None:
    t = time.perf_counter()
    print("make", make(), round(time.perf_counter() - t, 3))
    t = time.perf_counter()
    print("walk", walk(), round(time.perf_counter() - t, 3))
    t = time.perf_counter()
    print("sizes", sizes(), round(time.perf_counter() - t, 3))
    t = time.perf_counter()
    print("names", names(), round(time.perf_counter() - t, 3))
    t = time.perf_counter()
    print("remove", remove(), round(time.perf_counter() - t, 3))


if __name__ == "__main__":
    main()
