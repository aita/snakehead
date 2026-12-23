# error: 14:14: expected int, got str
"""An inherited __init__ takes the base's type arguments."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


class IntBox(Box[int]):
    pass


print(IntBox("a").x)
