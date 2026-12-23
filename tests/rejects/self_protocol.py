# error: 7:20: Self in a Protocol is not supported yet
"""Self in a Protocol is not supported yet."""
from typing import Protocol, Self


class P(Protocol):
    def f(self) -> Self: ...


def g(p: P) -> None:
    p.f()
