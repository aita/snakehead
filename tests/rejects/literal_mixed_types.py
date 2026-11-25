# error: 4:21: a Literal of values of different types (int and str) is not supported yet
from typing import Literal

def f(m: Literal[1, "a"]) -> int:
    return 1
