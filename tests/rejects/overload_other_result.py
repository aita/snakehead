# error: 7:1: this overload gives a float, which is not the implementation's result (int | str) nor part of it
from typing import overload

@overload
def f(x: int) -> int: ...
@overload
def f(x: str) -> float: ...
def f(x: int | str) -> int | str:
    return x

def main() -> None:
    print(f(1))
