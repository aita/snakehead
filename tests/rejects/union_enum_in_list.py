# error: 12:17: `in` on a list[Level | int] is not supported yet: an element's field cannot be compared as CPython does
"""An IntEnum member equals its int: a list of either is not searched yet."""
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


def f() -> bool:
    xs: list[int | Level] = [Level.LOW, 2]
    return 1 in xs
