# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A member of an IntEnum is an int and one of a StrEnum a str for isinstance(), where the values are a union of them too."""

from enum import IntEnum, StrEnum, Enum


class S(StrEnum):
    A = "a"


class I(int, Enum):
    A = 1


def i(n):
    if isinstance(n, int):
        return "int"
    return "no"


def s(n):
    if isinstance(n, str):
        return "str"
    return "no"


def l(n):
    return isinstance(n, list)


def d(n):
    return isinstance(n, dict)


def f(n):
    return isinstance(n, float)


def b(n):
    return isinstance(n, int)


def e(n):
    return isinstance(n, (int, str))


print(i(4), i("s"), i(3))
print(i(I.A))
print(s("q"), s(1), s("x"))
print(s(S.A))
print(l([]), l(1), l([1]))
print(d({}), d(1), d({1: 2}))
print(f(2.0), f(1), f(1.0))
print(b(True), b("x"), b(1))
print(e(S.A), e(I.A), e(1.5), e(1))
