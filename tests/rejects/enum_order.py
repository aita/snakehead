# error: 11:12: comparing State is not supported yet
from enum import Enum


class State(Enum):
    LOW = 1
    HIGH = 2


def f(a: State, b: State) -> bool:
    return a < b
