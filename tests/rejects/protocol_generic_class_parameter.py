# error: 15:34: Source[T], a Protocol given a type parameter of a function or a class, is not supported yet: give it a type
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


class H[T]:
    def __init__(self, s: Source[T]) -> None:
        self.s = s


print(H(Ints()).s.get())
