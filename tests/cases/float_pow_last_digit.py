# SPDX-License-Identifier: MIT
"""x ** 2.0, x ** -1.0, 2.0 ** x and math.pow() are what the C library's pow() gives, to the last digit, and not x * x, 1.0 / x or exp2(x),
which the C++ compiler takes them for where it knows an operand."""

import math
import sys


def square(x: float) -> float:
    return x**2


def square_by_float(x: float) -> float:
    r: float = x**2.0
    return r


def inverse(x: float) -> float:
    r: float = x**-1.0
    return r


def power_of_two(x: float) -> float:
    r: float = 2.0**x
    return r


def by_math(x: float) -> float:
    return math.pow(x, 2.0)


def by_name(x: float, n: float) -> float:
    r: float = x**n
    return r


# (a program for Windows has a pow() of its own in it, where CPython asks the system's: docs/differences.md)
if sys.platform != "win32":
    print(
        square(-1.3e11),
        square(1.3e11),
        1.3e11 * 1.3e11,
        square_by_float(1.3e11),
        by_math(1.3e11),
        by_name(1.3e11, 2.0),
    )
unlike = 0
for i in range(1, 4000):
    x = i * 1e9 + 1e5
    a = square(x)
    if a != x * x:
        unlike += 1
    if a != by_name(x, 2.0) or a != by_math(x) or a != square_by_float(x):
        print("another square", x)
    y = i / 7.0
    if inverse(y) != by_name(y, -1.0) or power_of_two(y / 9.0) != by_name(2.0, y / 9.0):
        print("another power", y)
if sys.platform != "win32":
    print(unlike)
