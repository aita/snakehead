# error: 6:7: a u8 where an int is expected: write int(x) (CPython would keep the u8, whose arithmetic wraps)
from snakehead.types import u8


def put(d: dict[int, int], k: u8) -> None:
    d[k] = 1
