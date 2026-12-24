# error: 15:12: this call through Pr.go gives a by keyword, where the parameter of A.go, which it may call, is b (CPython reads the names of the object's class): give it by position, or name it alike
from typing import Protocol


class Pr(Protocol):
    def go(self, a: int, b: int) -> int: ...


class A:
    def go(self, b: int, a: int) -> int:
        return a - b


def run(p: Pr) -> int:
    return p.go(a=1, b=2)


print(run(A()))
