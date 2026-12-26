# error: 18:1: A does not conform to the Protocol P: its name is a value of the class, which is not supported as a Protocol's property yet
from typing import Protocol


class P(Protocol):
    @property
    def name(self) -> str: ...


def f(p: P) -> None:
    print(p.name)


class A:
    name = "a"


f(A())
