"""Module constants, and the functions the generated C++ calls unqualified, in the methods of a class with
fields of the same names."""
from dataclasses import dataclass
from enum import Enum
from typing import Final

LIMIT: Final = 10
NAME: Final = "mod"
RATE: Final = 1.5


class Color(Enum):
    RED = 1


@dataclass
class V:
    x: int


def free(n: int) -> int:
    return n + 1


class A:
    def __init__(self) -> None:
        self.LIMIT = 7
        self.NAME = "field"
        self.RATE = 2.5
        self.repr_text = 1
        self.to_text = 2
        self.enum_name_ = 3
        self.enum_value_ = 4
        self.str_text = 5
        self.free = 6
        self.format = 7
        self.py_eq = 8
        self.fmod = 9
        self.floor = 10
        self.move = 11

    def go(self, c: Color, v: V) -> str:
        fs = [c, Color.RED]
        return f"{LIMIT + self.LIMIT} {NAME + self.NAME} {RATE + self.RATE} {c!r} {c} {c.name} {c.value} {v} {v!r} {fs} {free(1)} {v == V(1)} {7.5 % 2.0} {7.5 // 2.0}"

    def total(self) -> int:
        return (self.repr_text + self.to_text + self.enum_name_ + self.enum_value_ + self.str_text + self.free
                + self.format + self.py_eq + self.fmod + self.floor + self.move)

    def lam(self) -> list[int]:
        return sorted([3, 20, 1], key=lambda n: abs(n - LIMIT))


print(A().go(Color.RED, V(1)))
print(A().total(), A().lam())
