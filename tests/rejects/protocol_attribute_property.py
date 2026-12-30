# error: 18:7: A does not conform to the Protocol P: its name is a property, where P's is an attribute, which can be assigned too
from typing import Protocol


class P(Protocol):
    name: str


class A:
    @property
    def name(self) -> str:
        return "a"


def f(p: P) -> str:
    return p.name

print(f(A()))
