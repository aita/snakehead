# error: 7:14: tuple() of an Any is not supported (an Any holds no tuple)
from typing import Any


def f(x: Any) -> int:
    match x:
        case tuple():
            return 1
        case _:
            return 0
