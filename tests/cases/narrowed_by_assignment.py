# SPDX-License-Identifier: MIT
"""A local given a value of one member of its union, or an object where it may be None, is of that
type until its next assignment, as in mypy."""


class Node:
    def __init__(self, k: int, nxt: "Node | None") -> None:
        self.k = k
        self.names = ["a"]
        self.nxt = nxt


def f() -> int:
    node: Node | None = None
    t = 0
    for i in range(25):
        node = Node(i, node if i % 10 else None)
        t += len(node.names) + node.k
    return t


def g(v: int | str, c: bool) -> int:
    v = 3
    if c:
        v = "abc"
        return len(v)
    v += 1
    return v + 1


def h(n: Node | None) -> int:
    while n is not None:
        n = n.nxt
        if n is None:
            n = Node(9, None)
            return n.k
    return 0


print(f(), g(1, True), g("x", False), h(Node(1, None)))
