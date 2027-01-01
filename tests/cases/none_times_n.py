# [None] * n where the hint says a list and None: `list[T | None] | None`, and in a generic class, whose C++ makes one allocation; and a list[Any].
from typing import Any


class Slots[T]:
    def __init__(self, size: int = 0) -> None:
        self.items: list[T | None] | None = None if size == 0 else [None] * size
        self.used = 0

    def add(self, x: T) -> None:
        items = self.items
        if items is None:
            items = [None] * 2
            self.items = items
        elif self.used == len(items):
            more: list[T | None] = [None] * (2 * len(items))
            for i in range(len(items)):
                more[i] = items[i]
            self.items = items = more
        items[self.used] = x
        self.used += 1


class Node:
    def __init__(self, name: str) -> None:
        self.name = name

    def __repr__(self) -> str:
        return self.name


def either(n: int) -> list[str | None] | int:
    if n < 0:
        return n
    return [None] * n


ints: Slots[int] = Slots()
for k in range(5):
    ints.add(k * 10)
print(ints.items, ints.used)
strs: Slots[str] = Slots(1)
strs.add("a")
strs.add("b")
print(strs.items, Slots[str](3).items, Slots[str]().items)
nodes: Slots[Node] = Slots()
nodes.add(Node("n"))
print(nodes.items)
maybe: Slots[int | None] = Slots(2)
maybe.add(None)
maybe.add(4)
print(maybe.items)
print(either(3), either(0), either(-1))
xs: list[float | None] | None = [None] * 2
print(xs)
ys: list[int | None] | None = [None] * -1
print(ys)


def tree(depth: int) -> list[Any]:
    out: list[Any] = [None] * 2
    if depth > 0:
        for i in range(2):
            out[i] = tree(depth - 1)
    return out


top = tree(1)
print(len(top), top[0] is None, tree(0)[1] is None)
