# error: 13:6: a property's setter and deleter are not supported yet (a read-only property is)
"""A property's setter is not supported yet (a read-only property is)."""


class P:
    def __init__(self) -> None:
        self._x = 0

    @property
    def x(self) -> int:
        return self._x

    @x.setter
    def x(self, v: int) -> None:
        self._x = v
