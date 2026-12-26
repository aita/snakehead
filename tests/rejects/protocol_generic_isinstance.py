# error: 15:26: isinstance() with a Protocol is not supported: it would need the members at run time (Protocols are checked when compiling)
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Ints:
    def get(self) -> int:
        return 1


def f(x: object) -> bool:
    return isinstance(x, Source)


print(f(Ints()))
