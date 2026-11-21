# error: 10:8: a State as a condition is not supported yet
from enum import Enum


class State(Enum):
    ON = 1


def f(s: State) -> bool:
    if s:
        return True
    return False
