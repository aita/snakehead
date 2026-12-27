# error: 17:1: No does not conform to the Protocol Pair[object, object]: it has no method both
from typing import Protocol


class Pair[A, B](Protocol):
    def both(self) -> tuple[A, B]: ...


def f(p: Pair[object, object]) -> None:
    pass


class No:
    pass


f(No())
