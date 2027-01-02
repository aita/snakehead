# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A mixin before dict, whose super() is only there below it; an abstract base."""
from collections import OrderedDict
from abc import ABC, abstractmethod


class Get:
    def first(self):
        return next(iter(self))

    def __getitem__(self, k):
        return ("got", super().__getitem__(k))


class D(Get, dict):
    pass


d = D(a=1, b=2)
print(d, d["a"], d.first(), len(d), isinstance(d, dict), isinstance(d, Get))


class Shape(ABC):
    @abstractmethod
    def area(self): ...


class Say:
    def say(self):
        return f"area {self.area()}"


class Sq(Say, Shape):
    def area(self):
        return 4


print(Sq().say(), isinstance(Sq(), Shape))


class Impl:
    def area(self):
        return 9


class Sq2(Impl, Shape):
    pass


print(Sq2().area())
