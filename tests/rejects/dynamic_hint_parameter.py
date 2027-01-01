# error: 14:14: expected int, got str
# SPDX-License-Identifier: MIT
# snakehead: dynamic
# (the None passes, the str does not: tests/cases/dynamic_none_returned.py)



def f(n: int) -> int:
    return n + 1


def g(v):
    print(v)
    return f(v)


print(g("a"), g(None))
