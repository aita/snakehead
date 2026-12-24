# error: 10:12: == on Level | int is not supported yet: a member's values cannot be compared as CPython does, or equal those of another
from enum import IntEnum


class Level(IntEnum):
    LOW = 1


def same(a: int | Level, b: int) -> bool:
    return a == b
