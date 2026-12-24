"""Comparisons of an int with an int literal, a range() counter, a constant, a fixed-width
value and a float: integers compare as integers, exactly (an int with a float too, not
after rounding the int to a float), around 2**53, at the 64-bit limits and below zero."""
from typing import Final

from snakehead.types import i32, u64

TWO53: Final = 9007199254740992
ODD: Final = TWO53 + 1


def same(n: int) -> bool:
    return n == 9007199254740993


def count_below(lo: int, hi: int, n: int) -> int:
    c = 0
    for i in range(lo, hi):
        if i < n:
            c += 1
    return c


def count_range(n: int) -> int:
    # the bound test of range(): a counter against an int bound
    c = 0
    for i in range(n - 3, n):
        if i != 9007199254740993:
            c += 1
    return c


def literals(n: int) -> None:
    print(n == 9007199254740993, n != 9007199254740993, n < 9007199254740993, n <= 9007199254740993)
    print(n > 9007199254740991, n >= 9007199254740993, 9007199254740993 > n, 9007199254740993 == n)
    print(9007199254740993 != n, 9007199254740993 <= n, 9007199254740991 < n, 9007199254740993 >= n)
    print(n - 1 < 9007199254740993 < n + 2, n < 9007199254740993 <= n + 1)


def limits(top: int, bottom: int) -> None:
    print(top > 9223372036854775806, top == 9223372036854775806, top != 9223372036854775806)
    print(9223372036854775806 < top, top >= 9223372036854775807, top <= 9223372036854775806)
    print(bottom == -9223372036854775807, bottom < -9223372036854775807, -9223372036854775807 > bottom)
    print(bottom <= -9223372036854775807, -9223372036854775807 == bottom)


def negatives(n: int) -> None:
    print(n == -9007199254740993, n > -9007199254740993, -9007199254740993 < n, n != -9007199254740993)
    print(n < -1, n == -9007199254740992, -1 > n, 0 != n)


def counters(n: int) -> None:
    for i in range(TWO53 - 1, TWO53 + 3):
        print(i, i == n, i < n, n > i, i >= n, n != i)


def constants(n: int) -> None:
    print(n == ODD, n < ODD, ODD > n, n != ODD, ODD == float(TWO53), ODD > float(TWO53))
    print(TWO53 == float(TWO53), float(ODD) < ODD, float(ODD) == TWO53)


def floats(n: int, m: int) -> None:
    print(m == float(n), m > float(n), float(n) < m, float(n) == n, m != 2.0**53)
    print(m >= 9007199254740992.0, 9007199254740992.0 >= m, n == 2.0**53, -m < -9007199254740992.0)
    big = 2**62 - 1 + 2**62
    print(big == 9.223372036854775807e18, big < 9.223372036854775807e18, big > 9.2e18)
    print(float(big) > big, big != float(big), -big - 1 == -9.223372036854775808e18)


def fixed(top: int) -> None:
    big = u64(9223372036854775807)
    small = u64(9007199254740993)
    w = i32(-5)
    print(big == top, big > top - 1, top - 1 < big, big != 9223372036854775806)
    print(small == 9007199254740993, small > TWO53, small == float(TWO53), small > float(TWO53))
    print(big == float(top), big < 9.223372036854775807e18, small != 9007199254740992)
    print(w == -5, w < 0, -6 < w, w > -2147483648, w == -5.0, w < -4.5)


def main() -> None:
    n = 2**53
    print(same(n), same(n + 1), count_below(n - 2, n + 4, n + 1), count_range(n + 2))
    literals(n)
    literals(n + 2)
    top = 2**62 - 1 + 2**62
    limits(top, -top - 1)
    negatives(-n)
    negatives(-n - 1)
    counters(n + 1)
    constants(n)
    constants(n + 1)
    floats(n, n + 1)
    fixed(top)


if __name__ == "__main__":
    main()
