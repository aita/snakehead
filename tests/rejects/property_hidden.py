# error: 13:9: x is a read-only property of P: a field cannot hide it (CPython: AttributeError: property 'x' of 'Q' object has no setter)
"""A field of a subclass cannot hide a read-only property."""


class P:
    @property
    def x(self) -> int:
        return 1


class Q(P):
    def __init__(self) -> None:
        self.x = 3
