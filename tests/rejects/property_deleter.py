# error: 13:6: a property's deleter is not supported yet
"""A property's deleter is not supported yet (its getter and setter are)."""


class P:
    def __init__(self) -> None:
        self._x = 0

    @property
    def x(self) -> int:
        return self._x

    @x.deleter
    def x(self) -> None:
        self._x = 0
