# error: 10:13: the Enum State is supported only as State.MEMBER
from enum import Enum


class State(Enum):
    ON = 1


def f() -> int:
    kinds = State
    return 0
