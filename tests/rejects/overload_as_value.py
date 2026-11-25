# error: 13:31: the overloaded function f as a value is not supported yet: call it
from collections.abc import Callable
from typing import overload

@overload
def f(x: int) -> int: ...
@overload
def f(x: str) -> str: ...
def f(x: int | str) -> int | str:
    return x

def main() -> None:
    g: Callable[[int], int] = f
    print(g(1))
