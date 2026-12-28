# SPDX-License-Identifier: MIT
from dataclasses import dataclass


class Shape:
    def __init__(self, n: int) -> None:
        self.n = n

    def area(self, k: int) -> int:
        return self.n * k

    @staticmethod
    def unit(x: float) -> float:
        return x / 2

    @classmethod
    def of(cls, n: int) -> str:
        return cls.__name__ + str(n)


class Square(Shape):
    def area(self, k: int) -> int:
        return self.n * self.n * k


@dataclass(frozen=True)
class V:
    x: int

    def twice(self) -> int:
        return self.x * 2

    @staticmethod
    def zero() -> int:
        return 0

    @classmethod
    def called(cls, n: int) -> str:
        return cls.__name__ * n


@dataclass(frozen=True)
class W:
    v: V
    names: tuple[str, int]
    s: Shape | None = None

    @staticmethod
    def one() -> int:
        return 1
