# error: 12:5: the property v of Fixed has the name of a field of its base class Box (line 7): not supported yet (make it a property of Box too)
"""A read-only property under the name of a generic base's field."""


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class Fixed(Box[int]):
    @property
    def v(self) -> int:
        return 5


print(Fixed(1).v)
