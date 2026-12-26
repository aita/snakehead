# error: 18:12: name may be used before it is assigned
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


def f(c: Color) -> str:
    if c is Color.RED:
        name = "red"
    elif c is Color.GREEN:
        print("no name")
    elif c is Color.BLUE:
        name = "blue"
    return name
