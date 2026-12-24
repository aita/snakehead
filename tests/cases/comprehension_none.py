# SPDX-License-Identifier: MIT
"""None as a comprehension's element where an object, a Protocol's value or a function, or None, is expected."""
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from typing import Protocol


@dataclass
class Node:
    n: int


class Sized(Protocol):
    def size(self) -> int: ...


class Box:
    def size(self) -> int:
        return 7


def make(n: int) -> list[Node | None]:
    return [None for _ in range(n)]


def count(xs: list[Node | None]) -> int:
    return len([x for x in xs if x is not None])


def twice(x: int) -> int:
    return 2 * x


def main() -> None:
    slots = make(3)
    print(slots, count(slots))
    slots[1] = Node(5)
    print(slots, count(slots))

    grid: list[list[Node | None]] = [[None for _ in range(2)] for _ in range(2)]
    grid[1][0] = Node(1)
    print(grid)

    by_name: dict[str, Node | None] = {name: None for name in ("a", "b")}
    by_name["b"] = Node(2)
    print(by_name)

    boxes: list[Sized | None] = [None for _ in range(2)]
    boxes[0] = Box()
    print([0 if b is None else b.size() for b in boxes])

    calls: list[Callable[[int], int] | None] = [None for _ in range(2)]
    calls[1] = twice
    for f in calls:
        print(-1 if f is None else f(4))

    mixed: list[Node | None] = [None if i % 2 else Node(i) for i in range(4)]
    print(mixed)
    print(count([None for _ in range(4)]))


main()
