"""from __future__ import annotations (PEP 563): every annotation is postponed, so a class
defined below may be named unquoted in parameter, return, variable and field annotations, as
a quoted one may. Snakehead reads annotations lazily either way (PEP 649, CPython 3.14), so
the import changes nothing else."""
from __future__ import annotations
from __future__ import division, generator_stop  # no-ops, accepted as CPython accepts them

from collections.abc import Iterator
from dataclasses import dataclass, field


@dataclass
class Node:
    value: int
    tree: Tree | None = None
    children: list[Node] = field(default_factory=list)

    def add(self, value: int) -> Node:
        child = Node(value, self.tree)
        self.children.append(child)
        if self.tree is not None:
            self.tree.grew()
        return child

    def walk(self) -> Iterator[Node]:
        todo: list[Node] = [self]
        while todo:
            n = todo.pop(0)
            todo = n.children + todo
            yield n


class Tree:
    def __init__(self, root_value: int) -> None:
        self.count = 1
        self.root: Node = Node(root_value)
        self.root.tree = self

    def grew(self) -> None:
        self.count += 1

    def deepest(self) -> Node:
        best: Node = self.root
        for n in self.root.walk():
            if n.value > best.value:
                best = n
        return best


def build(values: list[int]) -> Tree:
    tree = Tree(0)
    node: Node = tree.root
    for v in values:
        node = node.add(v) if v % 2 == 0 else tree.root.add(v)
    return tree


def total(tree: Tree) -> int:
    return sum(n.value for n in tree.root.walk())


def depth(node: "Node") -> int:
    d = 1
    for c in node.children:
        d = max(d, 1 + depth(c))
    return d


def main() -> None:
    tree = build([4, 1, 6, 3, 8])
    print(tree.count, total(tree))
    print(tree.deepest().value, depth(tree.root))
    print([n.value for n in tree.root.walk()])


if __name__ == "__main__":
    main()
