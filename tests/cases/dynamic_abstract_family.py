# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method that its base declares with @abstractmethod, called on values of no known type: the class below has
the one that runs, a class in between may leave it to the one above, and an abstract method with a body is still
reached through super()."""
from abc import ABC, abstractmethod


class Shape(ABC):
    def __init__(self, name):
        self.name = name

    @abstractmethod
    def area(self):
        pass

    @abstractmethod
    def describe(self, prefix):
        return prefix + self.name

    def twice(self):
        return self.area() * 2


class Square(Shape):
    def __init__(self, side):
        Shape.__init__(self, "square")
        self.side = side

    def area(self):
        return self.side * self.side

    def describe(self, prefix):
        return super().describe(prefix) + " of " + str(self.side)


class Circle(Shape):
    def __init__(self, r):
        Shape.__init__(self, "circle")
        self.r = r

    def area(self):
        return 3 * self.r * self.r

    def describe(self, prefix):
        return prefix + "round"


class Dot(Circle):
    def __init__(self):
        Circle.__init__(self, 0)


class Other:
    def area(self):
        return -1

    def describe(self, prefix):
        return prefix + "other"


def total(items):
    n = 0
    for it in items:
        n += it.area()
    return n


def names(items):
    return [it.describe("a ") for it in items]


def main():
    items = [Square(2), Circle(1), Dot(), Square(3), Other()]
    print(total(items), names(items))
    print([s.twice() for s in items[:4]])
    mixed = [Square(1), 5]
    try:
        print(total(mixed))
    except AttributeError as e:
        print("AttributeError:", e)


main()
