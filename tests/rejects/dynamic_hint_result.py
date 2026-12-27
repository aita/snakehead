# error: 9:12: expected int, got str
# SPDX-License-Identifier: MIT
# snakehead: dynamic



def f(k) -> int:
    v = "a" * k
    return v


print(f(2))
