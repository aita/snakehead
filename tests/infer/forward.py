"""A forward reference without hints: methods of Node whose parameters are a Node and a
Tree, defined below; snakehead annotate adds from __future__ import annotations."""


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.next: Node | None = None

    def link(self, o):
        self.next = o
        return self

    def owner(self, t):
        return t.size


class Tree:
    def __init__(self) -> None:
        self.size = 2


def main() -> None:
    n = Node(1).link(Node(2))
    print(n.owner(Tree()))


if __name__ == "__main__":
    main()
