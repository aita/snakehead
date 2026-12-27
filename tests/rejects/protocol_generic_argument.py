# error: 18:1: Ints does not conform to the Protocol Source[str]: its method get is () -> int, where Source[str]'s is () -> str
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f(s: Source[str]) -> str:
    return s.get()


f(Ints())
