# error: 5:15: type[list[int]] is not supported yet (a class, an Enum, int, float, bool, str or Any)
"""type[X] of a generic type (a list's) is not a class: not supported yet."""


def f(t: type[list[int]]) -> None:
    pass
