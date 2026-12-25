# SPDX-License-Identifier: MIT
"""How threads that share nothing scale: every thread does the same work, so the time should not grow with their number.

    python bench/threads/scale.py THREADS

Prints for each load the seconds of one thread, of THREADS threads, and how many threads' worth of work that is.
"""

import sys
from threading import Thread
from time import perf_counter


class Tree:
    def __init__(self, left: "Tree | None", right: "Tree | None") -> None:
        self.left = left
        self.right = right


def build(depth: int) -> Tree:
    if depth == 0:
        return Tree(None, None)
    return Tree(build(depth - 1), build(depth - 1))


def nodes(t: Tree) -> int:
    n = 1
    if t.left is not None:
        n += nodes(t.left)
    if t.right is not None:
        n += nodes(t.right)
    return n


def floats(out: list[int], who: int) -> None:
    inside = 0
    for row in range(500):
        for col in range(1000):
            a = col / 400.0 - 2.0
            b = row / 250.0 - 1.0
            x = 0.0
            y = 0.0
            for _ in range(200):
                x, y = x * x - y * y + a, 2.0 * x * y + b
                if x * x + y * y > 4.0:
                    break
            else:
                inside += 1
    out[who] = inside


def trees(out: list[int], who: int) -> None:
    total = 0
    for _ in range(120):
        total += nodes(build(14))
    out[who] = total


def words(out: list[int], who: int) -> None:
    count: dict[str, int] = {}
    seed = 1
    for _ in range(3000000):
        seed = (seed * 1103515245 + 12345) % 2147483648
        w = "w" + str(seed % 5000)
        count[w] = count.get(w, 0) + 1
    out[who] = len(count)


def timed(load: str, threads: int) -> float:
    out = [0] * threads
    ts: list[Thread] = []
    for i in range(threads):
        if load == "floats":
            ts.append(Thread(target=floats, args=(out, i)))
        elif load == "trees":
            ts.append(Thread(target=trees, args=(out, i)))
        else:
            ts.append(Thread(target=words, args=(out, i)))
    begun = perf_counter()
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    took = perf_counter() - begun
    assert all(n == out[0] for n in out)
    return took


def main() -> None:
    threads = int(sys.argv[1]) if len(sys.argv) > 1 else 4
    for load in ["floats", "trees", "words"]:
        one = min(timed(load, 1) for _ in range(3))
        many = min(timed(load, threads) for _ in range(3))
        print(
            f"{load}: {one:.3f} s, {threads} threads {many:.3f} s: {threads * one / many:.2f} threads' worth"
        )


if __name__ == "__main__":
    main()
