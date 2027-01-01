# SPDX-License-Identifier: MIT
# Classes below abc's ABC: their objects are followed as those of any class (flow_test.py).
import abc
from abc import ABC, abstractmethod


class Shape(ABC):
    @abstractmethod
    def area(self): ...

    def twice(self):
        return [self.area(), self.area()]


class Square(Shape):
    def __init__(self, s):
        self.s = s

    def area(self):
        return self.s * self.s


class Circle(Shape):
    def __init__(self, r):
        self.r = r

    def area(self):
        return 3.0 * self.r


class Named(abc.ABC):
    def __init__(self, name):
        self.name = name


def total(shapes):
    t = 0
    for s in shapes:
        t += s.area()
    return t


print(total([Square(2), Circle(1)]), Square(3).twice())
print(Named("a").name)
