# error: 4:1: a generic Protocol is not supported yet
from typing import Protocol

class SupportsLess[T](Protocol):
    def less(self, other: T) -> bool: ...

def f(x: SupportsLess[int]) -> None:
    pass
