# error: 4:10: a Literal in a union with other types is not supported yet
from typing import Literal

def f(m: Literal["a"] | None) -> int:
    return 1
