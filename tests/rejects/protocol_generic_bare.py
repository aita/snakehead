# error: 14:10: the generic class Source needs its type arguments here: Source[T]
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f(s: Source) -> int:
    return 1


f(Ints())
