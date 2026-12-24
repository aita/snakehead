# error: 14:12: narrow(Circle, x) of a Square always raises TypeError
from snakehead.types import narrow


class Circle:
    pass


class Square:
    pass


def f(s: Square) -> Circle:
    return narrow(Circle, s)
