# error: 13:18: Both has a member size of its own or of another base with another type
from typing import Protocol


class Sized(Protocol):
    def size(self) -> int: ...


class Weighed(Protocol):
    def size(self) -> float: ...


class Both(Sized, Weighed, Protocol):
    pass


def total(x: Both) -> None:
    x.size()


print(total)
