"""a class whose class methods are inherited in another module"""

from typing import Self


def _private(n: int) -> int:
    return n + 100


class Node:
    def __init__(self, name: str, n: int = 1) -> None:
        self.name = name
        self.n = _private(n)

    @classmethod
    def parse(cls, text: str) -> "Node":
        x = cls(text.strip(), n=2)
        return x

    @classmethod
    def named(cls, name: str) -> Self:
        return cls(name).twice()

    def twice(self) -> Self:
        self.name += self.name
        return self

    @staticmethod
    def tag(n: int) -> str:
        return "<" + str(n) + ">"

    @classmethod
    def title(cls) -> str:
        return cls.__name__ + cls.tag(1)

    def show(self) -> str:
        return self.title() + self.name + self.tag(self.n)
