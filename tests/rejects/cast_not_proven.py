# error: 14:12: cast(Square, x) of a Shape: a cast is accepted only where the value is one already
from typing import cast


class Shape:
    pass


class Square(Shape):
    pass


def f(s: Shape) -> Square:
    return cast(Square, s)
