# error: 11:12: sorting State members is not supported: an Enum has no order
from enum import Enum


class State(Enum):
    ON = 1
    OFF = 2


def f(s: set[State]) -> list[State]:
    return sorted(s)
