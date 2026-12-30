# error: 15:18: expected int, got str
# SPDX-License-Identifier: MIT
# snakehead: dynamic
# (a test that says nothing of the value, and one that the flow reads)


def f(n: int) -> int:
    return n


def h(v, loud):
    if v is None:
        return 0
    if loud:
        return f(v)
    return 0


print(h("a", False))
