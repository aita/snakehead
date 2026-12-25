# error: 7:10: a union of a NewType with its base, or with another of that base beside other types, is not supported yet: they are one type when the program runs
from typing import NewType

A = NewType("A", int)


def f(x: A | int) -> int:
    return x


print(f(1))
