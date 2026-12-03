"""u64 (snakehead.u64), a fixed-width storage type: an int stores into it with u64(x), which
faults with OverflowError for a negative x, as CPython raises; reading one gives an int.
wrap_u64() keeps a value modulo 2**64: CPython reads 2**64 - 1 back, Snakehead cannot (it does
not fit in a 64-bit int), so reading it is an OverflowError fault (documented). The last line
stores a negative int (OverflowError)."""
from dataclasses import dataclass

from snakehead import u64, wrap_u64


@dataclass
class Counter:
    hits: u64
    misses: u64 = u64(0)


def total(c: Counter) -> int:
    return c.hits + c.misses


def bump(c: Counter, n: int) -> None:
    c.hits = u64(c.hits + n)


def main() -> None:
    c = Counter(u64(5))
    bump(c, 10)
    c.misses = u64(2**40)
    print(c.hits, c.misses, total(c), c)
    big = u64(9223372036854775807)
    print(big, big - 1)
    w = wrap_u64(12345)
    print(w, w * 2)
    xs: list[u64] = [u64(1), u64(2)]
    xs.append(u64(3))
    print(xs[0] + xs[2], len(xs))
    n = -3
    print(u64(n))


if __name__ == "__main__":
    main()
