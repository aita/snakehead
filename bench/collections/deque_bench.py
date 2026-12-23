# SPDX-License-Identifier: MIT
"""deque: a queue, both ends, a window (maxlen), iteration, indexing and rotate, timed.

    python bench/collections/deque_bench.py
    snakehead run --release bench/collections/deque_bench.py

Each line is a row's name, a checksum (the same under CPython and compiled) and the best of
three runs in nanoseconds per operation.
"""

from collections import deque
from collections.abc import Callable
from time import perf_counter

N = 1_000_000


def queue() -> int:
    d: deque[int] = deque(range(1000))
    total = 0
    for i in range(N):
        d.append(i)
        total += d.popleft()
    return total


def fill_drain() -> int:
    d: deque[int] = deque()
    total = 0
    for i in range(N):
        d.append(i)
    while d:
        total += d.popleft()
    return total


def both_ends() -> int:
    d: deque[int] = deque()
    total = 0
    for i in range(N // 2):
        d.append(i)
        d.appendleft(i)
    while d:
        total += d.pop() - d.popleft()
    return total


def window() -> int:
    d: deque[int] = deque(maxlen=100)
    for i in range(N):
        d.append(i)
    return sum(d)


def iterate() -> int:
    d = deque(range(N))
    total = 0
    for x in d:
        total += x
    return total


def index() -> int:
    d = deque(range(1000))
    total = 0
    for i in range(N):
        total += d[i % 1000]
    return total


def rotate() -> int:
    d = deque(range(1000))
    for _ in range(N // 100):
        d.rotate(100)
    return d[0]


def objects() -> int:
    d: deque[str] = deque()
    words = ["a", "bb", "ccc"]
    total = 0
    for i in range(N):
        d.append(words[i % 3])
        if len(d) > 100:
            total += len(d.popleft())
    return total


def row(name: str, f: Callable[[], int]) -> None:
    best = 1e9
    total = 0
    for _ in range(3):
        t = perf_counter()
        total = f()
        best = min(best, perf_counter() - t)
    print(f"{name:12} {total:16} {best / N * 1e9:8.2f}")


def main() -> None:
    row("queue", queue)
    row("fill_drain", fill_drain)
    row("both_ends", both_ends)
    row("window", window)
    row("iterate", iterate)
    row("index", index)
    row("rotate", rotate)
    row("objects", objects)


main()
