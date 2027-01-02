# SPDX-License-Identifier: MIT
"""Typed classes that give the attributes of a class of dynamic code other values: in the class's body and in __init__."""
from shapes import Held, Shape


class Square(Shape):
    sides: int = 4
    names: list[str] = ["square"]
    scale: float = 2.5
    kind: str = "flat"


class Noted(Square):
    sides: int = 5


class More(Held):
    def __init__(self, n: int) -> None:
        self.count = n


print(Shape().text())
print(Square().text())
print(Noted().text())
for twice in (Held().doubled(), More(21).doubled()):
    if isinstance(twice, int):   # (a method without a hint gives an Any)
        print(twice)
