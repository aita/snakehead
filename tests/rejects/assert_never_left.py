# error: 10:22: assert_never() of a value that may still be Literal['b']
from typing import Literal, assert_never

def f(m: Literal["a", "b"]) -> int:
    if m == "a":
        return 1
    elif m == "a":
        return 2
    else:
        assert_never(m)
