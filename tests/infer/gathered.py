# SPDX-License-Identifier: MIT
"""*args without a hint: the one type of what the calls give."""


def f(*args):
    t = 0
    for a in args:
        t += a
    return t


def h(a, *rest, sep="-"):
    print(a, rest, sep)


print(f(1, 2, 3), f())
h(1, "x", "y", sep="+")
h(2)
