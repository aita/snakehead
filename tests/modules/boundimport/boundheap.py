# SPDX-License-Identifier: MIT
# Generic classes whose bounds are names of this module, or of one only it imports.
import heapq
from typing import Protocol

from snakehead.types import Ordered


class Sized(Protocol):
    def size(self) -> int: ...


class Shape:
    def area(self) -> int:
        return 0


class Heap[T: Ordered]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def put(self, x: T) -> None:
        heapq.heappush(self.items, x)

    def get(self) -> T:
        return heapq.heappop(self.items)


class Crate[T: Sized]:
    def __init__(self) -> None:
        self.items: list[T] = []

    def put(self, x: T) -> None:
        self.items.append(x)

    def total(self) -> int:
        return sum(x.size() for x in self.items)


class Floor[S: Shape]:
    def __init__(self, first: S) -> None:
        self.first = first

    def area(self) -> int:
        return self.first.area()
