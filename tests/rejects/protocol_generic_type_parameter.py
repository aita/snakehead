# error: 14:20: Source[T], a Protocol given a type parameter of a function or a class, is not supported yet: give it a type
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f[T](s: Source[T], x: T) -> T:
    return s.get()


print(f(Ints(), 2))
