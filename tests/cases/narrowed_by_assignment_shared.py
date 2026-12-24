# SPDX-License-Identifier: MIT
"""A variable that functions share, assigned an object and set to None by a call: read as what it
holds then."""


class C:
    def __init__(self, k: int) -> None:
        self.k = k

    def __bool__(self) -> bool:
        return self.k > 0


class D(C):
    pass


last: C | None = None
u: int | str = 1


def clear() -> None:
    global last, u
    last = None
    u = "z"


def show(c: C | None) -> str:
    return "none" if c is None else str(c.k)


def f() -> None:
    global last, u
    last = D(4)
    u = 7
    clear()
    print(
        isinstance(last, D),
        show(last),
        "yes" if last else "no",
        last is None,
        u,
        isinstance(u, int),
    )


def g(x: C | None, y: int | str) -> None:
    def reset() -> None:
        nonlocal x, y
        x = None
        y = "q"

    x = D(5)
    y = 8
    reset()
    print(
        isinstance(x, D),
        show(x),
        "yes" if x else "no",
        x is None,
        y,
        isinstance(y, int),
    )


f()
g(None, 1)
last = C(3)
u = 4
clear()
print(show(last), u, isinstance(last, D))


def compared(a: int | str, b: int | str) -> bool:
    return a == b


print(compared(1, 1), compared(1, "1"), compared("a", "a"))
