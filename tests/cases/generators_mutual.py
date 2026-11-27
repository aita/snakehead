"""Generators that make each other: ping and pong delegating to each other with yield from,
and a walk over a tree of two kinds of nodes where each kind's generator loops over the
other's, with a finally around its yields (a region, whose member functions are defined after
the generators too)."""
from collections.abc import Iterator


def ping(n: int) -> Iterator[int]:
    if n > 0:
        yield from pong(n - 1)


def pong(n: int) -> Iterator[int]:
    yield n
    yield from ping(n)


class Group:
    def __init__(self, name: str, items: "list[Item]") -> None:
        self.name = name
        self.items = items


class Item:
    def __init__(self, name: str, groups: list[Group]) -> None:
        self.name = name
        self.groups = groups


def walk_group(g: Group, depth: int) -> Iterator[str]:
    try:
        yield "  " * depth + "group " + g.name
        for it in g.items:
            for line in walk_item(it, depth + 1):
                yield line
    finally:
        print("left group", g.name)


def walk_item(it: Item, depth: int) -> Iterator[str]:
    yield "  " * depth + "item " + it.name
    for g in it.groups:
        yield from walk_group(g, depth + 1)


def main() -> None:
    for x in ping(3):
        print(x)
    leaf = Group("leaf", [Item("a", []), Item("b", [])])
    root = Group("root", [Item("c", [leaf]), Item("d", [])])
    for line in walk_group(root, 0):
        print(line)
    for line in walk_group(root, 0):
        print("first only:", line)
        break


if __name__ == "__main__":
    main()
