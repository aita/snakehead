# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The order methods of @dataclass(order=True) on objects held as Anys.
from dataclasses import dataclass


@dataclass(order=True)
class A:
    x: int = 0
    y: str = "y"


@dataclass
class N:
    x: int = 0


class S(A):
    pass


def f(a, b, c, n):
    print(a < b, a <= b, a > b, a >= b, a < a, a <= a)
    print(sorted([c, b, a]), min([b, a]), [a] < [b])
    try:
        print(n < n)
    except TypeError as e:
        print(e)
    try:
        print(a < n)
    except TypeError as e:
        print(e)


f(A(1), A(1, "z"), A(2), N(1))
f(S(1), S(1, "z"), S(2), N(1))
