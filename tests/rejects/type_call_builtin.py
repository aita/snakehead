# error: 6:12: calling a type[int] is not supported yet (a type[C] of a class C is)
"""Calling a type[int] value is not supported yet."""


def f(t: type[int]) -> int:
    return t(3)
