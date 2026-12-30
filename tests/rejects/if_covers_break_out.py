# error: 11:1: f can reach its end without returning a int
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


def f(c: Color) -> int:
    if c is Color.RED:
        return 1
    elif c is Color.GREEN or c is Color.BLUE:
        print("no return")
