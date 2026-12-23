# error: 7:14: set() of an Any is not supported (an Any holds no set)
from typing import Any


def f(x: Any) -> int:
    match x:
        case set():
            return 1
        case _:
            return 0
