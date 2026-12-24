# SPDX-License-Identifier: MIT
"""Typed classes beside dynamic code (snakehead::dyn::ClassTable): defaults of class types and of
default_factory, Protocol fields, a typed __exit__, typed lists read, copied and kept shared."""
from __future__ import annotations

import copy
from dataclasses import dataclass, field
from typing import Protocol

import loose


class Guard:
    def __init__(self, n: int) -> None:
        self.n = n

    def __enter__(self) -> Guard:
        return self

    def __exit__(self, t: object, e: object, tb: object) -> bool:
        print("exit")
        return self.n > 1


@dataclass
class Bag:
    name: str
    xs: list[int] = field(default_factory=list)
    n: int = 3
    ks: list[str] = field(default_factory=lambda: ["a"])


class Box:
    def __init__(self) -> None:
        self.xs = [3, 1, 2]
        self.ys = self.xs
        self.ss = ["a", "b"]
        self.ps = [("k", 1), ("l", 2)]


class Node:
    def __init__(self, name: str, first: Node | None = None) -> None:
        self.name = name
        self.first = first
        self.peers: list[Node] = []
        self.same = self.peers
        self.other: list[Node] = []


@dataclass
class D:
    a: list[int]
    b: list[int]
    names: list[str] = field(default_factory=list)


class Shape(Protocol):
    def area(self) -> float: ...


class Square:
    def __init__(self, s: float) -> None:
        self.s = s

    def area(self) -> float:
        return self.s * self.s


class Holder:
    def __init__(self, shape: Shape) -> None:
        self.shape = shape

    def swap(self, shape: Shape) -> None:
        self.shape = shape


def main() -> None:
    loose.use(Guard(1), False)
    loose.use(Guard(2), True)
    try:
        loose.use(Guard(1), True)
    except ValueError as e:
        print("left", e)
    loose.show(loose.make(Bag))
    b = Box()
    c = copy.deepcopy(b)
    c.xs.append(5)
    print(c.xs, c.ys, b.xs, b.ys)
    s = copy.copy(b)
    s.xs.append(6)
    print(b.xs, s.ys)
    b.xs.pop()
    loose.reads(b)
    n = Node("n")
    m = Node("m")
    n.peers.append(m)
    n.peers.append(n)
    m.other = n.peers
    m.peers = n.peers
    k = copy.deepcopy(n)
    k.peers.append(Node("new"))
    print(len(k.same), len(k.peers[0].other), len(k.peers[0].peers), k.peers[1] is k, len(n.peers), k.peers[0].name)
    shared = [1, 2]
    ds = [D(shared, shared), D(shared, [1, 2])]
    es = copy.deepcopy(ds)
    es[0].a.append(3)
    print(es, ds)
    h = Holder(Square(2.0))
    h.swap(Square(3.0))
    print(h.shape.area(), Node("a", n).first is n)


main()
