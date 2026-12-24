# SPDX-License-Identifier: MIT
# heapq's functions on a list of objects that an expression gives: evaluated once, first.
import heapq


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "V") -> bool:
        return self.n < other.n


class H:
    def __init__(self) -> None:
        self.items: list[V] = []

    def get(self) -> list[V]:
        print("get", end=" ")
        return self.items


def main() -> None:
    h = H()
    for n in [3, 1, 2]:
        heapq.heappush(h.get(), V(n))
    print(heapq.heappop(h.get()).n, heapq.heapreplace(h.get(), V(9)).n)
    rows = {"a": [V(4), V(2)]}
    heapq.heapify(rows["a" + ""])
    print(rows["a"][0].n, heapq.heappushpop(h.get(), V(0)).n)


main()
