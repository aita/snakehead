# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance(x, list) leaves x the list it is: what is changed after it is no copy of a list whose
element type is written, nor are heapq's and bisect's changes."""

import bisect
import heapq
from typing import Any


def change(xs: Any, v: Any) -> None:
    if isinstance(xs, list):
        xs.append(v)
        xs[0] = 9
        xs += [7]
        xs.extend([5])
        xs.insert(1, 4)
        xs[0] += 1
        del xs[2]
        xs.sort()
        print(len(xs), xs[0], xs[-1], 7 in xs, [x + 1 for x in xs], xs == xs[:])


def refuses(xs, v):
    if not isinstance(xs, list):
        raise TypeError("no list")
    xs.append(v)
    return len(xs)


def heaps():
    h: list[int] = []
    for x in [3, 1, 2]:
        heapq.heappush(h, x)
    print(h, heapq.heappushpop(h, 0), heapq.heapreplace(h, 8), h)
    t = 0
    while h:
        t = t * 10 + heapq.heappop(h)
    print(t, h)
    k: list[tuple[float, str]] = [(2.5, "b"), (0.5, "a"), (1.5, "c")]
    heapq.heapify(k)
    print(k[0], heapq.heappop(k), len(k))
    s: list[str] = ["b", "d"]
    bisect.insort(s, "c")
    print(s)


def main():
    typed: list[int] = [1, 2]
    change(typed, 3)
    print(typed)
    of_any = [1, 2.5]
    change(of_any, 3)
    print(of_any, refuses(of_any, None), refuses(typed, 6), typed)
    try:
        refuses((1, 2), 3)
    except TypeError as e:
        print(e)
    heaps()


main()
