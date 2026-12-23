# error: 20:5: x overrides P.x, a property with a setter, without one: not supported (mypy: a read-only property cannot override a read-write one)
"""A subclass's read-only property over a base's with a setter: mypy rejects it."""


class P:
    def __init__(self) -> None:
        self._x = 0

    @property
    def x(self) -> int:
        return self._x

    @x.setter
    def x(self, v: int) -> None:
        self._x = v


class Q(P):
    @property
    def x(self) -> int:
        return 1
