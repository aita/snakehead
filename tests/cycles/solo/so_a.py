"""Imports so_b, calls its f() before assigning x, then again after."""
import so_b


def first() -> None:
    try:
        so_b.f()
    except AttributeError:
        print("so_a: AttributeError caught")


first()
x: int = 1
so_b.f()
