"""The imported half of tests/modules/cycles: a base class whose method cycles.py overrides
to call back into walk() here (a cycle across the two modules, through a virtual call), a
self-recursive function that raises, and functions on no cycle."""


class Bad(Exception):
    pass


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def visit(self, depth: int) -> int:
        return depth + self.n


def walk(node: Node, depth: int) -> int:
    if depth > 3:
        return depth
    return node.visit(depth + 1)


def countdown(n: int) -> int:
    if n < 0:
        raise Bad()
    if n == 0:
        return 0
    return countdown(n - 1)


def leaf(n: int) -> int:
    return n + 1


def twice(n: int) -> int:
    return leaf(leaf(n))
