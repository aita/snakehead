# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A generator expression that reads several names of the function around it, some set again before it, some after it and some
never: each as it is when the generator runs."""


def before_and_after(a=None):
    if a is None:
        a = 5
    n = 1
    g = (x + a * 100 + n for x in [1, 2])
    n = 3
    return list(g)


def three(a, b, c):
    a = a or 5
    g = ((c, a, b, x) for x in "xy" if a != b)
    b = "B"
    return list(g)


def nested(a=None):
    a = a or 5
    n = 1
    g = ((a, n, tuple((n, a, x, y) for y in range(n))) for x in [1, 2])
    n = 2
    return list(g)


def two_on_a_line(a=None):
    a = a or 5
    n = 1
    g, h = ((a, n, x) for x in [1]), ((n, a, x) for x in [2])
    n = 3
    return list(g), list(h)


def in_a_loop():
    out = []
    a = 0
    for k in range(3):
        a += k
        n = k
        g = ((n, a, k, x) for x in [1])
        n = -k
        out.append(list(g))
    return out


class C:
    def __init__(self, n):
        self.n = n

    def go(self, k, a=None):
        a = a or 7
        g = (x + self.n + k + a * 1000 for x in [1, 2])
        self.n = 50
        k = 500
        return list(g)


print(before_and_after(), before_and_after(7))
print(three(0, 2, 3))
print(nested())
print(two_on_a_line())
print(in_a_loop())
print(C(3).go(4))
