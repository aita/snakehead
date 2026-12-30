# error: 14:10: Source takes 1 type argument(s), not 2
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f(s: Source[int, str]) -> int:
    return 1


f(Ints())
