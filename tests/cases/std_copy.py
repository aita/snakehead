# SPDX-License-Identifier: MIT
"""copy from typed code: a copy is of its argument's type (CPython's own tests of it are run by
tests/cpython_lib_test.py)."""
import copy
from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


class Node:
    def __init__(self, name: str, tags: list[str]) -> None:
        self.name = name
        self.tags = tags
        self.next: Node | None = None
        self.color = Color.RED
        self.at = (1, 2.5)


class Leaf(Node):
    def __init__(self, name: str) -> None:
        super().__init__(name, [])
        self.weight = 1.5


class Counted:
    def __init__(self, n: int) -> None:
        self.n = n

    def __copy__(self) -> "Counted":
        return Counted(self.n + 1)

    def __deepcopy__(self, memo: object) -> "Counted":
        return Counted(self.n + 100)


@dataclass(frozen=True)
class Frozen:
    size: int
    names: list[str]


def main() -> None:
    a = Node("a", ["x"])
    b = Node("b", ["y"])
    a.next = b
    b.next = a
    s = copy.copy(a)
    s.tags.append("shared")
    s.name = "s"
    print(a.name, a.tags, s.name, s.tags, s.next.name if s.next is not None else None, s.color, s.at)
    d = copy.deepcopy(a)
    d.tags.append("own")
    if d.next is not None:
        d.next.name = "b2"
        if d.next.next is not None:
            d.next.next.name = "the copy itself"
    print(a.tags, d.tags, b.name, d.name, d.color, d.at)
    leaf = copy.deepcopy(Leaf("leaf"))
    print(leaf.name, leaf.weight, leaf.tags, type(leaf).__name__)
    print(copy.copy(Counted(1)).n, copy.deepcopy(Counted(1)).n)
    f = Frozen(1, ["x"])
    g = copy.deepcopy(f)
    g.names.append("y")
    print(f, g, f == copy.copy(f))
    numbers = [3, 1, 2]
    more = copy.copy(numbers)
    more.sort()
    print(numbers, more, copy.deepcopy(4) + 1, copy.copy("text").upper())


if __name__ == "__main__":
    main()
