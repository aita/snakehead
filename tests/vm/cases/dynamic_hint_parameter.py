# SPDX-License-Identifier: MIT
# snakehead: mode=python
def f(n: int) -> int:
    return n + 1


def g(v):
    print(v)
    return f(v)


print(g("a"), g(None))
