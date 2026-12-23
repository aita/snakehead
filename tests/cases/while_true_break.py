# SPDX-License-Identifier: MIT
"""A name that every `break` of a `while True` loop comes after is assigned after the loop."""


def first(xs: list[int], least: int) -> int:
    i = 0
    while True:
        x = xs[i]
        if x >= least:
            break
        try:
            i += 1
            y = xs[i]
            if y < 0:
                x = -y
                break
        except IndexError:
            x = 0
            break
    return x


print(first([1, 5, 9], 4), first([1, -5, 9], 4), first([1, 2], 4))
