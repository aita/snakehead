# python: >= 3.14
"""heapq's max-heap functions (new in CPython 3.14) from snakehead's standard modules, against
CPython's: corpus_test skips it under an older CPython (the oracle's 3.12)."""

import heapq


def main() -> None:
    h = [1, 5, 3, 8, 2, 9, 4]
    heapq.heapify_max(h)
    print(h)
    heapq.heappush_max(h, 6)
    heapq.heappush_max(h, 10)
    print(h)
    out: list[int] = []
    while h:
        out.append(heapq.heappop_max(h))
    print(out)
    h = [7, 3, 5]
    heapq.heapify_max(h)
    print(heapq.heapreplace_max(h, 1), h, heapq.heappushpop_max(h, 9), h, heapq.heappushpop_max(h, 2), h)
    empty: list[int] = []
    print(heapq.heappushpop_max(empty, 4), empty)
    words = ["pear", "fig", "apple", "kiwi"]
    heapq.heapify_max(words)
    print(heapq.heappop_max(words), words)
    fs = [2.5, -1.0, 0.5, -0.0, 0.0]
    heapq.heapify_max(fs)
    print(fs, heapq.heappop_max(fs), fs)
    tasks: list[tuple[int, str]] = []
    for t in [(3, "write"), (1, "plan"), (3, "test"), (2, "eat")]:
        heapq.heappush_max(tasks, t)
    print([heapq.heappop_max(tasks) for _ in range(4)])


if __name__ == "__main__":
    main()
