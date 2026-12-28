# error: 8:9: auto() after a member whose value is no int written out is not supported in a class with int and Enum
# snakehead: dynamic
from enum import Enum, auto


class N(int, Enum):
    A = "3"
    B = auto()
