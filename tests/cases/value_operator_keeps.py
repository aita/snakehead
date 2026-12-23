# SPDX-License-Identifier: MIT
"""An operator of a frozen dataclass (a value) that keeps the object it is given: the object outlives
the function that makes it, given to the operator there or to a function that hands it on."""
from dataclasses import dataclass


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


KEPT: list[Node] = []


@dataclass(frozen=True)
class V:
    x: int

    def __add__(self, o: Node) -> int:
        KEPT.append(o)
        return self.x + o.n

    def __sub__(self, o: Node) -> Node:
        return o

    def __mul__(self, o: Node) -> int:  # only reads it
        return self.x * o.n


def add(k: int) -> int:
    b = Node(k + 1)
    return V(k) + b


def hand(v: V, o: Node) -> int:
    return v + o


def handed(k: int) -> int:
    b = Node(k + 20)
    return hand(V(k), b)


def back(k: int) -> Node:
    b = Node(k + 40)
    return V(k) - b


def read(k: int) -> int:
    b = Node(k + 60)
    return V(k) * b


def fill(k: int) -> int:
    a = Node(k * 7)
    b = Node(k * 11)
    c = Node(k * 13)
    return a.n + b.n + c.n


def main() -> None:
    total = 0
    nodes: list[Node] = []
    for i in range(5):
        total += add(i) + handed(i) + read(i)
        nodes.append(back(i))
        total += fill(i + 100)
    print(total, [p.n for p in KEPT], [p.n for p in nodes])


main()
