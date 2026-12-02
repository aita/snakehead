"""heapq from snakehead's standard modules (stdlib/heapq.py), against CPython's."""

import heapq
from collections.abc import Iterator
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
    # nsmallest and nlargest of any iterable
    print(heapq.nsmallest(3, sevens(10)), heapq.nlargest(2, sevens(10)), heapq.nsmallest(2, "hello"), heapq.nlargest(5, iter([3, 1])))
    # merge: sorted inputs into one; equal values in the order of their iterables
    print([x for x in heapq.merge([1, 4, 7], [2, 5], [3], empty, [0, 9])])
    print([x for x in heapq.merge([7, 4], [5, 2], empty, [9], reverse=True)], [x for x in heapq.merge(empty)])
    print([x for x in heapq.merge(["a", "c"], ["b"], "ad")], [x for x in heapq.merge(sevens(4), [2, 3])])
    print([x for x in heapq.merge([0.0, 1.0], [-0.0, 1.0], [0.0])], [x for x in heapq.merge([-0.0], [0.0], reverse=True)])
    print([t for t in heapq.merge([(1, "b"), (2, "a")], [(1, "a"), (3, "c")])])
    print([x for x in heapq.merge([3, 1], [2])])


def sevens(n: int) -> Iterator[int]:
    for i in range(n):
        yield (i * 7) % 5


if __name__ == "__main__":
    main()
