# SPDX-License-Identifier: MIT
"""Classes defined inside classes: named A.B from outside, B in the body of A, self.B and cls.B in its methods."""
from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from enum import Enum, Flag, IntEnum
from typing import Protocol, TypedDict


class Tree:
    """A tree of numbers."""

    @dataclass
    class Node:
        value: int
        left: Tree.Node | None = None
        right: "Tree.Node | None" = None

        def total(self) -> int:
            t = self.value
            if self.left is not None:
                t += self.left.total()
            if self.right is not None:
                t += self.right.total()
            return t

    class Error(Exception):
        def __init__(self, at: int) -> None:
            super().__init__(f"at {at}")
            self.at = at

    def __init__(self) -> None:
        self.root: Tree.Node | None = None
        self.make: Callable[[int], Tree.Node] = lambda v: self.Node(v, self.root)

    def add(self, v: int) -> Node:
        if v < 0:
            raise self.Error(v)
        self.root = self.make(v)
        return self.root

    def values(self) -> Iterator[int]:
        n = self.root
        while n is not None:
            yield n.value
            n = n.left

    @classmethod
    def single(cls, v: int) -> Node:
        return cls.Node(v)


class Shape:
    class Kind(Enum):
        ROUND = "ro"
        SQUARE = "sq"

        def label(self) -> str:
            return self.name.lower()

    class Level(IntEnum):
        LOW = 1
        HIGH = 2

    class Opt(Flag):
        A = 1
        B = 2

    class Point:
        class Unit:
            NAME = "mm"

        def __init__(self, x: int) -> None:
            self.x = x
            self.unit = self.Unit()

        def label(self) -> str:
            return f"at {self.x}"

    class Named(Protocol):
        def label(self) -> str: ...

    class Row(TypedDict):
        x: int

    class Box[T]:
        def __init__(self, item: T) -> None:
            self.item = item

    DEFAULT = Kind.SQUARE
    sizes = [len(Kind.ROUND.value), 7]

    def __init__(self, kind: Kind = Kind.ROUND, at: Point | None = None) -> None:
        self.kind = kind
        self.at = at if at is not None else self.Point(0)

    def is_round(self) -> bool:
        return self.kind is self.Kind.ROUND

    @staticmethod
    def origin() -> Point:
        return Shape.Point(0)


class Circle(Shape):
    class Center(Shape.Point):
        def far(self) -> bool:
            return self.x > 3

    def __init__(self) -> None:
        super().__init__(self.Kind.ROUND, self.Center(9))


@dataclass(order=True)
class Conf:
    @dataclass(frozen=True)
    class Db:
        host: str = "h"
        port: int = 1

    name: str
    db: Db = field(default_factory=Db)
    more: "dict[str, Db]" = field(default_factory=dict)


def label(x: Shape.Named) -> str:
    return x.label()


def main() -> None:
    t = Tree()
    for i in range(4):
        t.add(i)
    assert t.root is not None
    print(t.root.total(), t.root, list(t.values()))
    try:
        t.add(-1)
    except Tree.Error as e:
        print("error", e, e.at, repr(e), type(e).__name__, type(e).__qualname__)
    n = Tree.Node(5, Tree.Node(6))
    print(n, isinstance(n, Tree.Node), n == Tree.Node(5, Tree.Node(6)), Tree.single(3))
    print(Tree.Node, type(n), Tree.Node.__name__, Tree.Node.__qualname__, Tree.Node.__module__)
    match n:
        case Tree.Node(value=v, left=Tree.Node(value=w)):
            print(v, w)
    c = Circle()
    print(c.is_round(), c.at.x, isinstance(c.at, Circle.Center), Circle.Point(3).x, Circle.origin().x, c.at.unit.NAME)
    print(Shape.Kind.ROUND, repr(Shape.Kind("sq")), Shape.Kind["ROUND"], Shape.Level.HIGH + 1, Shape.Opt.A | Shape.Opt.B, repr(Shape.Level.LOW), repr(Shape.Opt.A))
    print(Shape.Kind, Shape.Point, Circle.Center, Shape.Point.Unit, Shape.DEFAULT, Shape.sizes, [k for k in Shape.Kind])
    try:
        print(Shape.Kind("zz"))
    except ValueError as e:
        print(e)
    match c.kind:
        case Shape.Kind.ROUND:
            print("round")
        case Shape.Kind.SQUARE:
            print("square")
    row: Shape.Row = {"x": 1}
    box: Shape.Box[int] = Shape.Box(3)
    print(label(c.at), Shape.Kind.ROUND.label(), row, box.item + 1, isinstance(box, Shape.Box), type(box).__name__)
    conf = Conf("a", Conf.Db(port=3))
    conf.more["x"] = Conf.Db()
    print(conf, conf.db == Conf.Db("h", 3), {conf.db: 1}[Conf.Db("h", 3)])


if __name__ == "__main__":
    main()
