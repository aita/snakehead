# SPDX-License-Identifier: MIT
import bisect
import functools as ft
import heapq

from shapes import Base, Mine, Pair


@ft.total_ordering
class Far(Base):
    def __ge__(self, other: Base) -> bool:
        print("Far.ge", end=" ")
        return self.n >= other.n


a = [Mine(1), Mine(3), Mine(5)]
print(bisect.bisect_left(a, Mine(3)), Mine(1) < Mine(2), Mine(1) >= Mine(2))
print(Far(1) < Far(2), Far(1) > Far(2), Far(2) <= Far(2), Far(2) >= Far(2))
heap = [Mine(4), Mine(2), Mine(9)]
heapq.heapify(heap)
print(heapq.heappop(heap).n, [x.n for x in sorted(a, reverse=True)])
p, q = Pair(1, "a"), Pair(2, "b")
print(p <= q, p > q, p >= p, max(p, q).value)
