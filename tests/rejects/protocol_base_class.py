# error: 9:12: a Protocol's bases are Protocols: Plain is not one
from typing import Protocol


class Plain:
    n = 1


class Both(Plain, Protocol):
    def close(self) -> None: ...


def shut(x: Both) -> None:
    x.close()


print(shut)
