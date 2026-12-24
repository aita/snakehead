# error: 6:1: generic overloads are not supported yet
# (the parameters are not the implementation's)
from typing import overload

@overload
def f[T](x: list[T]) -> T: ...
@overload
def f(x: str) -> str: ...
def f(y: list[int] | str) -> int | str:
    return "a"

def main() -> None:
    print(f("a"))
