# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""** of ints with a negative exponent and a SystemExit's code, in a module of which other names are Anys."""

import sys


def p(a, b):
    return a**b


def ip(x, e):
    x **= e
    return x


def code(f):
    try:
        f()
    except SystemExit as e:
        return e.code


def a():
    raise SystemExit((1, 2))


def b():
    raise SystemExit([3])


def c():
    sys.exit(4)


def d():
    raise SystemExit


mix = [1, "a"]
for m in mix:
    m = m * 2
    print(m)
m = None
print(p(2, -1), p(2, 3), ip(2, -2), ip(3, 2), pow(2, int("-3")), pow(2, int("3")))
print(code(a), code(b), code(c), code(d))
