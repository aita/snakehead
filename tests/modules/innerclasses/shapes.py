# SPDX-License-Identifier: MIT
from __future__ import annotations
from enum import Enum, IntEnum, Flag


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

            def __init__(self, n: int) -> None:
                self.n = n

        def __init__(self, x: int) -> None:
            self.x = x
            self.unit = self.Unit(1)

        def moved(self, by: int) -> Shape.Point:
            return Shape.Point(self.x + by)

    def __init__(self, kind: Kind, at: Point) -> None:
        self.kind = kind
        self.at = at

    def is_round(self) -> bool:
        return self.kind is self.Kind.ROUND

    def pick(self, k: "Kind | None" = None) -> list[Kind]:
        return [k if k is not None else self.Kind.SQUARE, *[x for x in self.Kind]]

    @staticmethod
    def origin() -> Point:
        return Shape.Point(0)


class Circle(Shape):
    class Center(Shape.Point):
        def far(self) -> bool:
            return self.x > 3

    def __init__(self) -> None:
        super().__init__(self.Kind.ROUND, self.Center(9))
