# error: 19:1: A does not conform to the Protocol P: its attribute name is of type int, where P's is of type str
from typing import Protocol


class P(Protocol):
    @property
    def name(self) -> str: ...


def f(p: P) -> None:
    print(p.name)


class A:
    def __init__(self) -> None:
        self.name = 3


f(A())
