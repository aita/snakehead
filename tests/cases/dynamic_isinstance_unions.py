# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance() with int | str and with a tuple: what it asks about is computed once."""

n = 0


def f(v):
    global n
    n += 1
    return v


def g():
    return (
        isinstance(f([]), (int, str)),
        isinstance(f("a"), int | str),
        isinstance(f(1.5), (int, (str, float))),
        n,
    )


print(g())


class A:
    pass


class B(A):
    pass


def h(x):
    return [
        isinstance(x, int | None),
        isinstance(x, A | str | None),
        isinstance(x, list | dict),
        isinstance(x, (A | int, str)),
    ]


print([h(x) for x in (1, None, B(), "s", [], {}, 1.5)])


def k(x):
    if isinstance(x, int | float):
        return x * 2
    if isinstance(x, str | None):
        return x or "none"
    return type(x).__name__


print([k(x) for x in (1, 2.5, "", None, [], "q", True)])
