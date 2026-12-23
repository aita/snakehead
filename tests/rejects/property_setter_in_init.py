# error: 8:9: self is used before every field is assigned: assign the fields first in __init__
"""`self.x = v` of a property with a setter runs a method on self: every field of __init__ comes
first."""


class P:
    def __init__(self) -> None:
        self.x = 1
        self._x = 0

    @property
    def x(self) -> int:
        return self._x

    @x.setter
    def x(self, v: int) -> None:
        self._x = v
