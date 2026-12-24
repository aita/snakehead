# error: 15:5: the setter of x takes str and its getter gives int: not supported yet (the same type in both)
"""A property whose setter takes another type than its getter gives (mypy accepts it) is not
supported yet."""


class P:
    def __init__(self) -> None:
        self._x = 0

    @property
    def x(self) -> int:
        return self._x

    @x.setter
    def x(self, v: str) -> None:
        self._x = int(v)
