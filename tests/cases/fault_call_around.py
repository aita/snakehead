# SPDX-License-Identifier: MIT
# A call of several lines that raises after a call on a later line of it: the traceback has its own line
import sys


def half(n: int) -> int:
    if n > 4:
        raise ValueError(n)
    return n


def f(n: int) -> int:
    return n


def g(k: int) -> int:
    return half(
        f(k)
        + half(
            k,
        ),
    )


print(g(len(sys.argv) + 2))
