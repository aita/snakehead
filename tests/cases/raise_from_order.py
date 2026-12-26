# SPDX-License-Identifier: MIT
"""raise C from y: y is evaluated before C is called."""


class E(Exception):
    def __init__(self, a: str = "d") -> None:
        print("made", a)
        super().__init__(a)


def f(x: Exception | None) -> Exception | None:
    print("f")
    return x


def k(y: Exception | None) -> None:
    try:
        raise E from f(y)
    except Exception as e:
        print(type(e).__name__, e, repr(e.__cause__))


def m() -> None:
    try:
        raise E("x") from E
    except Exception as e:
        print(type(e).__name__, e, repr(e.__cause__))
    try:
        raise E from ValueError("v")
    except Exception as e:
        print(type(e).__name__, e, repr(e.__cause__))
    try:
        raise E from None
    except Exception as e:
        print(type(e).__name__, e, e.__suppress_context__)


k(None)
k(KeyError("k"))
m()
