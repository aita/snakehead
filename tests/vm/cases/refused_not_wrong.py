# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What the VM does not run yet is a TypeError, never another value: a function of dynamic code given as a Callable of typed
# code, and a def in a loop whose default is the loop's variable, called through an Any
from collections.abc import Callable


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x)) + 1


def add(n):
    return n + 1


def text(n):
    return "x"


def right(f, args, want):
    try:
        return f(*args) == want
    except TypeError:
        return True


def make():
    out = []
    for k in range(3):

        def g(a, b=k):
            return (a, b)

        out.append(g)
    return out


t = [twice, 1][0]
print(right(t, (add, 1), 4), right(t, (text, 1), None), right(t, (3, 1), None))
for i, g in enumerate(make()):
    print(right(g, (1,), (1, i)), right(g, (1, 5), (1, 5)))
