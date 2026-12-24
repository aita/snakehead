# SPDX-License-Identifier: MIT
"""The size of an int, 64 or 32 bits, decides what wraps: a product or a sum of two numbers below 2**31 may,
in 32 bits, and one of two lengths' halves may not."""


def middle(xs: list[int]) -> int:
    lo, hi = 0, len(xs)
    if lo < hi:
        mid = lo + (hi - lo) // 2
        return xs[mid]
    return 0


def scaled(xs: list[int], i: int) -> int:
    if 0 <= i < 1000000000 and len(xs) > 1000:
        k = i * 4 // 4     # as i in 64 bits only
        if k < len(xs):
            return xs[k]
    return 0


def negated(xs: list[int], i: int) -> int:
    if i <= 0 and i > -len(xs):
        return xs[-i]
    return 0


def both(xs: list[int], i: int) -> int:
    if i > 0 and i + 1 < len(xs):
        return xs[i] + xs[i + 1]
    return 0


def next_(xs: list[int]) -> int:
    t = 0
    for i in range(len(xs)):
        if i + 1 < len(xs):
            t += xs[i + 1] - xs[i]
    return t


def main() -> None:
    xs = [3, 1, 4, 1, 5]
    print(middle(xs), scaled(xs, 2), negated(xs, -2), both(xs, 1), next_(xs))


main()
