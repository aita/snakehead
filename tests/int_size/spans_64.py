# SPDX-License-Identifier: MIT
# int-size: 64
"""As spans.py, at the edges of 64 bits."""
import math
import random
from snakehead.types import i64


def turns(a: int, b: int, k: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, k):
        out.append(i)
        if len(out) == 4:
            break
    return out


def caught(x: float) -> None:
    for k in range(4):
        try:
            print(int(x) if k == 0 else math.floor(x) if k == 1 else math.ceil(x) if k == 2 else round(x))
        except OverflowError as e:
            print("OverflowError", e)


def main() -> None:
    print(turns(-9223372036854775807, 9223372036854775807, 9223372036854775807), turns(0, 9223372036854775807, 4611686018427387905))
    print([i for i in reversed(range(-9223372036854775807, 9223372036854775807, 9223372036854775806 - len([])))])
    random.seed(8)
    print(random.randint(-9223372036854775808, 9223372036854775807), random.randint(0, 9223372036854775807), random.randrange(-9223372036854775807, 9223372036854775807, 1000))
    print(random.randint(-5000000000000000000, 5000000000000000000), random.getrandbits(63), random.randbytes(17))
    caught(3e9)
    print(i64(-9223372036854775808))


main()
