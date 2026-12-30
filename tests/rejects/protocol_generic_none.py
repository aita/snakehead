# error: 14:17: None as a type argument is not supported yet
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f(s: Source[None]) -> None:
    s.get()


class N:
    def get(self) -> None:
        print(1)


f(N())
