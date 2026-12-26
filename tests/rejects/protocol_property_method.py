# error: 19:1: A does not conform to the Protocol P: its name is a method, where P's is a property
from typing import Protocol


class P(Protocol):
    @property
    def name(self) -> str: ...


def f(p: P) -> None:
    print(p.name)


class A:
    def name(self) -> str:
        return "a"


f(A())
