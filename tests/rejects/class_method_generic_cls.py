# error: 11:16: cls(...) in a generic class is not supported yet: write Box(...)
"""cls(...) in a generic class is not supported yet."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    @classmethod
    def of(cls, x: T) -> "Box[T]":
        return cls(x)


print(Box.of(1).x)
