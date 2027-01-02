# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A bare return in a function that returns values elsewhere gives None."""


def f(x):
    if x > 2:
        return
    if x:
        return "a"
    return 1


print(f(3), f(1), f(0))


def g(x):
    if x:
        return x
    return


print(g(1), g(0), g("a"))


class A:
    def m(self, x):
        if x == 1:
            return self.n(x)
        if x == 2:
            return
        for i in range(3):
            pass

    def n(self, x):
        return


a = A()
print(a.m(1), a.m(2), a.m(3))
