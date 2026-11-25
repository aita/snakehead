# error: 5:1: generic overloads are not supported yet
from typing import overload

@overload
def f[T](x: list[T]) -> T: ...
@overload
def f(x: str) -> str: ...
def f(x: list[int] | str) -> int | str:
    return "a"

def main() -> None:
    print(f("a"))
