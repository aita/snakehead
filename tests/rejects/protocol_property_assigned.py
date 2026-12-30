# error: 11:5: name is a read-only property of P: it cannot be assigned
from typing import Protocol


class P(Protocol):
    @property
    def name(self) -> str: ...


def f(p: P) -> None:
    p.name = "x"
