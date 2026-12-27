# error: 13:12: S[int]: int does not meet the bound or constraints of T
from typing import Protocol


class Animal:
    pass


class S[T: Animal](Protocol):
    def get(self) -> T: ...


def f(s: S[int]) -> int:
    return 1
