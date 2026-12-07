# error: 18:12: cast(Sized, x) of a Box: a cast is accepted only where the value is one already
from typing import Protocol, cast


class Sized(Protocol):
    def size(self) -> int: ...


class Box:
    def __init__(self) -> None:
        self.n = 1

    def size(self) -> int:
        return self.n


def f(b: Box) -> Sized:
    return cast(Sized, b)
