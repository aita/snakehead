# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Objects of classes that have no field, made and given back by a method small enough to be done in place."""


class Shape:
    @classmethod
    def make(cls):
        return cls()

    def name(self):
        return "shape"

    def other(self):
        return Shape()


class Square(Shape):
    def name(self):
        return "square"


class Unit(Square):
    def __init__(self):
        pass

    def other(self):
        return Unit()


def pick(n):
    if n > 1:
        return Unit()
    return Square() if n else Shape()


kinds = [Shape, Square, Unit]
print([k.make().name() for k in kinds], [type(k.make()).__name__ for k in kinds])
print([pick(n).name() for n in range(3)], [type(pick(n).other()).__name__ for n in range(3)])
print(Shape.make() is Shape.make())
