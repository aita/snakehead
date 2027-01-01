# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The names of classes defined inside others, of an object whose class is known when the program
# runs: a dataclass's repr() and an Enum's error have the whole name, as type(x).__qualname__
from dataclasses import dataclass
from enum import Enum, IntEnum


class Outer:
    @dataclass
    class Item:
        k: int
        n: int = 0

        class Deep:
            def __init__(self, v):
                self.v = v

    class Color(Enum):
        RED = 1

    class Num(IntEnum):
        ONE = 1

    class Error(Exception):
        pass


@dataclass
class Sub(Outer.Item):
    z: int = 5


def attempt(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, type(e).__qualname__, e)


def main():
    for x in [Outer.Item(1), Sub(1), Outer.Color.RED, Outer.Num.ONE, Outer.Error("q"), Outer.Item.Deep(1).v]:
        print(x, [x], f"{x!r}", type(x), type(x).__name__, type(x).__qualname__)
    print(type(Outer.Item.Deep(1)).__qualname__)
    color = [Outer.Color][0]
    attempt(lambda: Outer.Color(5))
    attempt(lambda: color("a"))
    attempt(lambda: Outer.Num(5))
    try:
        raise Outer.Error("last")
    except Outer.Error as e:
        print(type(e).__name__, type(e).__qualname__, e)


main()
