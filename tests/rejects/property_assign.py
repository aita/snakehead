# error: 12:1: x is a read-only property of P: it cannot be assigned (CPython: AttributeError: property 'x' of 'P' object has no setter)
"""Assigning a read-only property is CPython's AttributeError: rejected."""


class P:
    @property
    def x(self) -> int:
        return 1


p = P()
p.x = 2
