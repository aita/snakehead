"""Optional functions, iterators, exceptions, classes, lists and strs of a module variable, a field or a
class attribute, None again after a call: checked where they are read."""

from collections.abc import Callable
from typing import ClassVar


def one() -> int:
    return 1


class A:
    f: ClassVar[Callable[[], int] | None] = one

    def __init__(self) -> None:
        self.g: Callable[[], int] | None = one


h: Callable[[], int] | None = one


def clear(a: A) -> None:
    global h
    A.f = None
    a.g = None
    h = None


def t1(a: A) -> int:
    if A.f is not None:
        clear(a)
        return A.f()
    return 0


def t2(a: A) -> int:
    k = 0
    if a.g is not None:
        clear(a)
        g = a.g
        k = g()
    return k


def t3(a: A) -> int:
    global h
    h = one
    if h is not None:
        clear(a)
        return h()
    return 0


for t in [t1, t2, t3]:
    try:
        print(t(A()))
    except TypeError as e:
        print("TypeError")
