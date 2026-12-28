# error: 18:7: C does not conform to the Protocol P: the parameter a of its method m is taken by position too, where P's a is one of any number
from typing import Protocol


class P(Protocol):
    def m(self, *a: int) -> int: ...


class C:
    def m(self, a: tuple[int, ...]) -> int:
        return len(a)


def f(p: P) -> int:
    return p.m(1, 2)


print(f(C()))
