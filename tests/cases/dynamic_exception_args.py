# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The args of an exception, used as a value."""


def f(x):
    if x:
        raise ValueError("a", x)
    return 1


def total(n):
    t = 0
    for i in range(n):
        t += i
    return t


for v in (0, 1, "s"):
    try:
        print(f(v), total(3))
    except ValueError as e:
        print(e.args, e.args[1], len(e.args))
        a = e.args
        print(a, repr(e), [x for x in e.args])
        x, y = e.args
        print(x, y)
