# error: 10:14: the generic class Box needs its type arguments here: Box[T]
"""A generic base class is named with its type arguments (mypy --strict: Missing type arguments)."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x


class IntBox(Box):
    pass


print(IntBox(1).x)
