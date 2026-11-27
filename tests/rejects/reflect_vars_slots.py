# error: 12:19: vars() of a P, a dataclass with slots=True: CPython raises TypeError
"""vars() of a slots=True dataclass: it has no __dict__ (CPython's TypeError)."""
from dataclasses import dataclass


@dataclass(slots=True)
class P:
    x: int = 1


def f(p: P) -> None:
    for k in vars(p):
        print(k)
