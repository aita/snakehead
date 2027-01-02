# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Methods of one name whose overrides give several types: an abstract one without a body, one that only raises, one that gives
None. The result is a union of them, on a class of abc's too."""
from abc import ABC, abstractmethod


class Shape(ABC):
    @abstractmethod
    def area(self): ...

    @abstractmethod
    def scale(self, k):
        ...


class Square(Shape):
    def __init__(self, s):
        self.s = s

    def area(self):
        return self.s * self.s

    def scale(self, k):
        return Square(self.s * k)


class Circle(Shape):
    def __init__(self, r):
        self.r = r

    def area(self):
        return 3.0 * self.r

    def scale(self, k):
        return Circle(self.r * k)


def total(shapes):
    t = 0
    for s in shapes:
        t += s.area()
    return t


print(total([Square(2), Circle(1)]))
print([s.scale(2).area() for s in [Square(2), Circle(1)]])
try:
    Shape()
except TypeError as e:
    print(e)


class Node:
    def value(self):
        return None

    def put(self, v):
        return v


class Text(Node):
    def value(self):
        return "a"

    def put(self, v):
        return v + 1


class Other(Node):
    def put(self, v):
        return v + "s"


nodes = [Node(), Text(), Other()]
print([n.value() for n in nodes], Text().put(1), Other().put("q"), Node().put(2.5))
