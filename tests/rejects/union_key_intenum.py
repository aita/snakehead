# error: 9:15: dict keys must be int, float, str, bool, an Enum or a tuple of them yet
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


def f(d: dict[int | Level, str]) -> None:
    pass
