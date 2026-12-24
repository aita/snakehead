# error: 6:7: a u64 where an int is expected: write int(x) (CPython would keep the u64, whose arithmetic wraps)
from snakehead.types import u64


def put(d: dict[int, int], k: u64) -> None:
    d[k] = 1
