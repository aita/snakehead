# error: 6:12: the branches are a u8 and an int: CPython keeps either object, so convert one (u8(x) of the other, or int(x) of this one)
from snakehead.types import u8


def pick(c: bool) -> int:
    return u8(250) if c else 1
