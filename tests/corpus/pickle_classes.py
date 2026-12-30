# SPDX-License-Identifier: MIT
"""pickle of objects of the program's classes, from typed code: the bytes of CPython's C pickler, and what is read back."""
from __future__ import annotations

import pickle
from dataclasses import dataclass, field
from typing import NamedTuple

from snakehead.types import narrow


@dataclass
class Point:
    x: int
    y: float = 0.5


@dataclass(frozen=True)
class Vec:
    x: float
    y: float


@dataclass(frozen=True)
class Name:
    text: str
    at: Vec


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.parent: Node | None = None
        self.children: list[Node] = []
        self.tags = ["t", name]

    def add(self, child: Node) -> Node:
        child.parent = self
        self.children.append(child)
        return child


class Leaf(Node):
    def __init__(self, name: str, weight: float) -> None:
        super().__init__(name)
        self.weight = weight
        self.at: tuple[int, str] | None = (3, "z")


class Empty:
    pass


class Row(NamedTuple):
    key: int
    text: str


@dataclass
class Config:
    name: str
    sizes: list[int]
    grid: list[list[int]]
    start: Point
    rows: list[Row] = field(default_factory=list)
    other: Config | None = None
    title: Name | None = None


class Outer:
    class Inner:
        def __init__(self) -> None:
            self.v = b"raw"


class Late:
    """One of its attributes comes after __init__"""

    late: int

    def __init__(self, name: str) -> None:
        self.name = name

    def set_late(self) -> None:
        self.late = 4

    def __repr__(self) -> str:
        try:
            return f"Late({self.name}, {self.late})"
        except AttributeError as e:
            return f"Late({self.name}): {e}"


def show(data: bytes) -> None:
    print(len(data), data)


def main() -> None:
    root = Node("root")
    a = root.add(Node("a"))
    a.add(Leaf("b", 1.5))
    for p in range(6):
        data = pickle.dumps(root, p)
        show(data)
        back = narrow(Node, pickle.loads(data))
        first = back.children[0]
        leaf = first.children[0]
        print(back.name, first.name, leaf.name, first.parent is back, leaf.parent is first, leaf.tags, type(leaf).__name__)
        if isinstance(leaf, Leaf):
            print(leaf.weight, leaf.at)
        back.add(Node("new"))
        print(len(back.children), len(root.children))
        c = Config("c", [1, 2], [[1], [2, 3]], Point(1), [Row(1, "one"), Row(2, "two")])
        c.title = Name("t", Vec(1.0, 2.0))
        c.other = c
        data = pickle.dumps(c, p)
        show(data)
        d = narrow(Config, pickle.loads(data))
        print(d.name, d.sizes, d.grid, d.start, d.rows, d.other is d, d.title)
        d.sizes.append(9)
        d.grid[0].append(7)
        print(d.sizes, d.grid, c.sizes)
        some = [Late("a"), Late("b")]
        some[1].set_late()
        for one in some:
            data = pickle.dumps(one, p)
            show(data)
            again = narrow(Late, pickle.loads(data))
            print(again, pickle.dumps(again, p) == data)
            for name, value in vars(again).items():
                print(name, value is not None)
        show(pickle.dumps(Empty(), p))
        print(isinstance(pickle.loads(pickle.dumps(Empty(), p)), Empty))
        show(pickle.dumps(Outer.Inner(), p))
        inner = pickle.loads(pickle.dumps(Outer.Inner(), p))
        if isinstance(inner, Outer.Inner):
            print(inner.v)
        show(pickle.dumps(Vec(1.0, 2.0), p))
        print(narrow(Vec, pickle.loads(pickle.dumps(Vec(1.0, 2.0), p))))


main()
