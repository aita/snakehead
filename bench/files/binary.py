# SPDX-License-Identifier: MIT
"""Binary files against CPython: python bench/files/binary.py, or snakehead run --release of it.

Makes a file of 100 MB in the current directory (removed after), then times, in seconds: writing it
line by line, its lines read by a for loop, all of it by one read(), and by reads of 64 bytes.
"""

import time

PATH = "bench_files.tmp"
LINE = b"some bytes of a line of text, fifty of them in all\n"
LINES = 2_000_000


def write() -> int:
    n = 0
    with open(PATH, "wb") as f:
        for _ in range(LINES):
            n += f.write(LINE)
    return n


def lines() -> int:
    n = 0
    with open(PATH, "rb") as f:
        for line in f:
            n += len(line)
    return n


def whole() -> int:
    with open(PATH, "rb") as f:
        return len(f.read())


def small() -> int:
    n = 0
    with open(PATH, "rb") as f:
        data = f.read(64)
        while data:
            n += len(data)
            data = f.read(64)
    return n


def main() -> None:
    a = time.perf_counter()
    n = write()
    b = time.perf_counter()
    same = lines() == n
    c = time.perf_counter()
    same = whole() == n and same
    d = time.perf_counter()
    same = small() == n and same
    e = time.perf_counter()
    with open(PATH, "wb"):
        pass   # (no os.remove yet: left empty)
    print(f"{n} bytes, the same read: {same}")
    print(f"write {b - a:.3f}  lines {c - b:.3f}  read() {d - c:.3f}  read(64) {e - d:.3f}")


main()
