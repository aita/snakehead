# SPDX-License-Identifier: MIT
"""Text files against CPython: python bench/files/text.py, or snakehead run --release of it.

Makes a file of 100 MB in the current directory, then times, in seconds: writing it line by line, its
lines read by a for loop, all of it by one read(), and print(file=) of a million short lines.
"""

import time

PATH = "bench_files.tmp"
LINE = "some characters of a line of text, fifty in all...\n"
LINES = 2_000_000


def write() -> int:
    n = 0
    with open(PATH, "w", encoding="utf-8") as f:
        for _ in range(LINES):
            n += f.write(LINE)
    return n


def lines() -> int:
    n = 0
    with open(PATH, encoding="utf-8") as f:
        for line in f:
            n += len(line)
    return n


def whole() -> int:
    with open(PATH, encoding="utf-8") as f:
        return len(f.read())


def printed() -> None:
    with open(PATH, "w", encoding="utf-8") as f:
        for i in range(1_000_000):
            print(i, "text", file=f)


def main() -> None:
    a = time.perf_counter()
    n = write()
    b = time.perf_counter()
    same = lines() == n
    c = time.perf_counter()
    same = whole() == n and same
    d = time.perf_counter()
    printed()
    e = time.perf_counter()
    with open(PATH, "w"):
        pass   # (left empty)
    print(f"{n} characters, the same read: {same}")
    print(f"write {b - a:.3f}  lines {c - b:.3f}  read() {d - c:.3f}  print(file=) {e - d:.3f}")


main()
