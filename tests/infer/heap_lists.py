# SPDX-License-Identifier: MIT
"""A list that a call fills: h = [] given to heapq.heappush, or to a function of a list[int]."""
import heapq
from heapq import heappush, heappop


def f(xs):
    h = []
    for x in xs:
        heapq.heappush(h, x)
    t = heapq.heappop(h)
    return t


def dijkstra(graph, start):
    dist = {start: 0}
    heap = []
    heappush(heap, (0, start))
    while heap:
        d, v = heappop(heap)
        if d > dist[v]:
            continue
        for w, c in graph[v]:
            nd = d + c
            if w not in dist or nd < dist[w]:
                dist[w] = nd
                heappush(heap, (nd, w))
    return dist


print(f([3, 1, 2]))
print(dijkstra({"a": [("b", 1), ("c", 5)], "b": [("c", 2)], "c": []}, "a"))


def k(a: list[int]) -> None:
    a.append(2)


def filled():
    h = []
    k(h)
    print(h)


filled()
