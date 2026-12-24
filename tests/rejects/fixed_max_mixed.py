# error: 6:19: max() mixing u8 and int: CPython gives either object back, so convert one
from snakehead.types import u8


def top(a: u8) -> int:
    return max(a, 100)
