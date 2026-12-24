# SPDX-License-Identifier: MIT
"""Constants that pass 32 bits on the way: with --int 32 65536 * 65536 is 0, and no index is proven by what it would be."""
K = 65536 * 65536
Z = 65536 * 32768


def div(n: int) -> int:
    return n // (65536 * 65536)


def named(n: int) -> int:
    return n % K


def at(xs: list[int]) -> int:
    if len(xs) > 2:
        return xs[65536 * 65536 + 1]
    return 0


def neg(xs: list[int]) -> int:
    if len(xs) > 2:
        return xs[Z - 1 - 2147483645]
    return 0


def step(xs: list[int]) -> int:
    t = 0
    for i in range(0, 3, 65536 * 65536 + 1):
        if i < len(xs):
            t += xs[i]
    return t


def main() -> None:
    for f in (div, named):
        try:
            print(f(7))
        except ZeroDivisionError:
            print("ZeroDivisionError")
    for g in (at, neg, step):
        try:
            print(g([1, 2, 3]))
        except IndexError:
            print("IndexError")


main()
