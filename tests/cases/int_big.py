"""Python's int of any size (docs/design/integers.md, C9a and C9c): literals and constants past
64 bits, folded exactly and written into the program's data; arithmetic that leaves the small
range and comes back; big ints as list elements, dict keys and in a collection's churn;
conversions to str, float, hash, formatting, int() of text and of a float; range() loops whose
values pass 64 bits."""
from collections.abc import Iterator
import math
from typing import ClassVar, Final

BIG: Final = 2**100
NEG: Final = -(1 << 70) + 5
BACK: Final = 2**64 - 2**64 + 7
TOP: Final = 2**63 - 1


class Limits:
    HUGE: ClassVar[int] = 10**30


def factorial(n: int) -> int:
    r = 1
    for i in range(2, n + 1):
        r *= i
    return r


def fib(n: int) -> int:
    a, b = 0, 1
    for _ in range(n):
        a, b = b, a + b
    return a


def churn(n: int) -> list[int]:
    xs: list[int] = []
    for i in range(n):
        xs.append(BIG + i if i % 2 == 0 else BIG)
    return xs


def first(a: int, b: int, step: int) -> list[int]:
    out: list[int] = []
    if step == 1:
        for i in range(a, b):
            out.append(i)
            if len(out) > 3:
                break
    else:
        for i in range(a, b, -3):
            out.append(i)
            if len(out) > 3:
                break
    return out


def counted(a: int, b: int) -> Iterator[int]:
    for i in range(a, b, 3):
        yield i


def wide(a: int, b: int) -> Iterator[int]:
    # a large step with a bound that may be big: a RangeLoop on big integers throughout (a step
    # past 2**61), here in a generator's frame
    for i in range(a, b, 2**62):
        yield i


def down(a: int, b: int) -> list[int]:
    out: list[int] = []
    for i in range(a, b, -5000):
        out.append(i)
    return out


def ranges() -> None:
    print(first(0, 2**70, 1), first(2**64, 2**64 + 2, 1), first(-(2**70), -(2**70) + 2, 1))
    print(first(2**63 - 2, 2**64, 1), first(-(2**63) + 1, -(2**64), -3), first(2**64, 0, 1))
    print(list(counted(2**62 - 4, 2**62 + 7)), list(counted(-5, 5)))
    total = 0
    for _ in range(2**64, 2**64 - 5, -1):
        total += 1
    for _ in range(2**64, 0):
        total += 1
    for i in reversed(range(2**63 - 4, 2**63 - 1)):
        total += i - 2**63
    print(total)
    # a start proven 64-bit whose values pass 64 bits within a few steps: counted from a base
    # (a counter read as itself would stop at 2**63)
    seen: list[int] = []
    for i in range(2**63 - 2, 2**63 + 2):
        seen.append(i - 2**63)
    for i in range(-(2**63) + 1, -(2**63) - 2, -1):
        seen.append(i + 2**63)
    for i in range(0, 2**65, 2**62):  # a large constant step: counted by steps
        seen.append(i >> 62)
    print(seen)
    print(list(wide(0, 2**65)), list(wide(-(2**64), 2**63)), list(wide(5, 3)))
    print(down(10, -20000), down(2**64, 2**64 - 12000), down(0, 1))


def main() -> None:
    x = 123456789012345678901234567890
    print(x, 2**64, x * 3, -x, 0xFFFFFFFFFFFFFFFFFFFF, 0b1 << 80)
    print(BIG, NEG, BACK, Limits.HUGE, BIG // 3, BIG % 7, BIG > x)
    print(TOP + 1, -(-TOP - 1), (-TOP - 1) // -1, 3 * 2**62)
    y = TOP
    y += 2**64
    print(y, y + 2**64, y * (1 << 64), y - 2**64 - TOP)
    print(factorial(30), fib(100), factorial(25) // factorial(23))
    print(-(2**62), -(2**62) - 1, 2**62 - 1, 2**62, (2**62) * 2 // 2)
    print(str(BIG), repr(-BIG), f"{BIG:x}", f"{BIG:,}", f"{-BIG:>40}", hex(BIG), bin(2**65))
    print(float(BIG), BIG / 3, int(1e30), int("9" * 40), int("-0x" + "f" * 20, 16), round(BIG, -25))
    print(hash(BIG) == hash(2**100), hash(-x) == hash(-123456789012345678901234567890))
    print(abs(NEG), divmod(BIG, -3), pow(3, 200, 10**40), pow(BIG, 2))
    print(BIG & (2**90 - 1) == 0, BIG | 1, BIG ^ BIG, ~BIG, BIG >> 98, -BIG >> 99)
    total = 0
    for _ in range(20):
        ys = churn(5000)
        total += ys[-1] - BIG + len(ys)
    d = {BIG: "a", 2**100: "b", 1: "c"}
    keep = [BIG, NEG, x]
    print(total, keep, len(d), d[BIG], sorted([BIG, -BIG, 0, x]))
    print(max(BIG, x), min(NEG, 0), sum([BIG, BIG, -BIG]), BIG == 2**100, BIG != x)
    print(2**100 // 3**20, 2**70 % 7, -(10**30) // 7)
    n = len(keep) * 10
    print(math.factorial(n), math.comb(4 * n, n), math.gcd(3**n * 2**70, 6**n), math.lcm(3**n, 2**n), math.isqrt(3**n))
    ranges()
    edges()


def walk(a: int, b: int, keep: list[int]) -> int:
    # bounds only known when it runs (snakehead::RangeLoop): the counter a machine integer
    # while the values are small, then big integers past the small range, through one body
    n = 0
    for i in range(a, b):
        keep.append(i)
        n += 1
    return n


def walk_down(a: int, b: int, keep: list[int]) -> int:
    n = 0
    for i in range(a, b, -3):
        keep.append(i)
        n += 1
    return n


def leap(a: int, b: int) -> list[int]:
    # a step past 2**61: big integers throughout
    out: list[int] = []
    for i in range(a, b, 2**62 + 5):
        out.append(i)
    return out


def first_past(a: int, b: int, limit: int) -> int:
    # a break on the big path
    for i in range(a, b):
        if i > limit:
            return i
    return -1


def edges() -> None:
    keep: list[int] = []
    print(walk(2**62 - 3, 2**62 + 3, keep), keep)
    keep.clear()
    print(walk(2**63 - 2, 2**63 + 2, keep), keep)
    keep.clear()
    print(walk(2**80, 2**80 + 2, keep), keep, walk(5, -(2**70), keep), walk(2**70, 3, keep))
    keep.clear()
    print(walk_down(-(2**62) + 4, -(2**62) - 6, keep), keep)
    keep.clear()
    print(walk_down(3, 2**70, keep), walk_down(2**70, 2**70 - 7, keep), keep)
    print(leap(0, 2**64), leap(-(2**63), 1))
    print(first_past(2**62 - 2, 2**90, 2**62 + 1))


if __name__ == "__main__":
    main()
