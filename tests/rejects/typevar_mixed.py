# error: 7:1: f has type parameters of its own and names the TypeVar T: write all of them one way
from typing import TypeVar

T = TypeVar("T")


def f[K](x: K, y: T) -> T:
    return y


print(f(1, 2))
