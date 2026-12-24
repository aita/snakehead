# error: 9:12: a u64 where an int is expected: write int(x) (CPython would keep the u64, whose arithmetic wraps)
from snakehead.types import u64


def bits(x: u64) -> int:
    n = 0
    if x & 1:
        n += 1
    return x >> 1


def main() -> None:
    print(bits(u64(3)))
