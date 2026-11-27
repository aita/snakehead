"""heapq from snakehead's standard modules (stdlib/heapq.py), against CPython's."""

import heapq
from heapq import heappop, heappush


def drain(h: list[int]) -> list[int]:
    out: list[int] = []
    while h:
        out.append(heappop(h))
    return out


def main() -> None:
    h: list[int] = []
    for x in [5, 3, 8, 1, 9, 2, 7]:
        heappush(h, x)
    print(h)
    print(drain(h))
    xs = [9, 4, 7, 1, 8, 2, 6, 3, 5, 0]
    heapq.heapify(xs)
    print(xs)
    print(heapq.heappushpop(xs, -1), heapq.heappushpop(xs, 10), xs)
    print(heapq.heapreplace(xs, 4), xs)
    print(heapq.nsmallest(3, [5, 1, 4, 1, 5, 9, 2, 6]), heapq.nlargest(3, [5, 1, 4, 1, 5, 9, 2, 6]))
    print(heapq.nsmallest(0, [1]), heapq.nlargest(10, [3, 1, 2]))
    # tuples: (priority, name), as a priority queue holds them
    tasks: list[tuple[int, str]] = []
    heappush(tasks, (3, "write"))
    heappush(tasks, (1, "plan"))
    heappush(tasks, (2, "test"))
    heappush(tasks, (1, "eat"))
    while tasks:
        prio, name = heappop(tasks)
        print(prio, name)
    words = ["pear", "fig", "apple", "kiwi"]
    heapq.heapify(words)
    print(heappop(words), words)
    fs = [2.5, -1.0, 0.5, -0.0, 0.0]
    heapq.heapify(fs)
    print(fs, heappop(fs), fs, heapq.heapreplace(fs, 9.5), fs)
    empty: list[int] = []
    print(heapq.heappushpop(empty, 4), empty)


if __name__ == "__main__":
    main()
