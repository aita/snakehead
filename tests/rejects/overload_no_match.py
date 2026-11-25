# error: 12:11: no overload of f takes (float)
from typing import overload

@overload
def f(x: int) -> int: ...
@overload
def f(x: str) -> str: ...
def f(x: int | str) -> int | str:
    return x

def main() -> None:
    print(f(1.5))
