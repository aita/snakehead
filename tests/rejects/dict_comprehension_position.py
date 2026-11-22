# error: 6:13: a dict or set comprehension is supported as the whole value of an assignment or a return yet
from collections.abc import Callable


def f(xs: list[int]) -> None:
    total = {x: x for x in xs}.keys()
