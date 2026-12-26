# error: 18:1: C does not conform to the Protocol P: its method m is (int | str) -> None, where P's is (int | None) -> None
from typing import Protocol


class P(Protocol):
    def m(self, a: int | None) -> None: ...


class C:
    def m(self, a: int | str) -> None:
        print(a)


def f(p: P) -> None:
    p.m(None)


f(C())
