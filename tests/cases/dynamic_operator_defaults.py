# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Operators' methods that take more than the other operand
from dataclasses import dataclass


class Money:
    def __init__(self, n):
        self.n = n

    def __add__(self, o, more=7):
        return ("add", self.n, o, more)

    def __sub__(self, o=1):
        return ("sub", self.n, o)

    def __mul__(self, *o):
        return ("mul", self.n, o)

    def __truediv__(self, o, *rest, **named):
        return ("div", self.n, o, rest, sorted(named))


class Coin(Money):
    def __add__(self, o, more=8):
        return ("coin", self.n, o, more)

    def __sub__(self, o=2):
        return ("coin sub", self.n, o)


@dataclass(frozen=True)
class Point:
    x: int

    def __add__(self, o, more=9):
        return (self.x, o, more)


def main():
    for o in [Money(1), Coin(2)]:
        print(o + 3, o - 3, o * 3, o / 3)
        print(o.__add__(3), o.__add__(3, 4), o.__add__(3, more=5), o.__sub__(), o.__truediv__(1, 2, k=3))
    for p in [Point(1), Money(3)]:
        print(p + 2)


main()
