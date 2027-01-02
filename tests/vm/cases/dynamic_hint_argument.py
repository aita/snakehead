# SPDX-License-Identifier: MIT
# snakehead: mode=python
# (through a name without a hint, and in a try as well: a literal there is refused too)


def f(n: int) -> int:
    return n + 1


def word():
    return "a"


v = word()
try:
    print(f(v))
except TypeError as e:
    print(e)
