# error: 7:1: Named, a Protocol with Ordered among its bases, has other members too: not supported yet
from typing import Protocol

from snakehead.types import Ordered


class Named(Ordered, Protocol):
    name: str


def f[T: Named](x: T) -> T:
    return x


print(f)
