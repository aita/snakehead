# error: 18:7: C does not conform to the Protocol P: the parameter a of its method m is taken by keyword alone, where P's a is taken by position too
from typing import Protocol


class P(Protocol):
    def m(self, a: int, b: int) -> int: ...


class C:
    def m(self, *, a: int, b: int) -> int:
        return a - b


def f(p: P) -> int:
    return p.m(1, 2)


print(f(C()))
