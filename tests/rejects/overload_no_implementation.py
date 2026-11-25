# error: 7:1: the overloads of f need an implementation: a def of it without @overload after them
from typing import overload

@overload
def f(x: int) -> int: ...
@overload
def f(x: str) -> str: ...

def main() -> None:
    print(f(1))
