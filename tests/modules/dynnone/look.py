"""Typed code that calls dynamic code's methods."""

from family import Base


def look(b: Base) -> None:
    r = b.f(4)
    if isinstance(r, str):
        print("str", r)
    elif isinstance(r, int):
        print("int", r)
    else:
        print("other")
    if b.h() is None:
        print("none")
