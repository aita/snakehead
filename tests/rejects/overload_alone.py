# error: 6:1: Single overload definition, multiple required
from typing import overload


@overload
def f(x: int) -> int: ...
def f(x: int) -> int:
    return x
