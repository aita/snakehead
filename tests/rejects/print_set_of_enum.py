# error: 10:11: printing a set[Color] is not supported yet
from enum import Enum


class Color(Enum):
    RED = 1


def f(s: set[Color]) -> None:
    print(s)
