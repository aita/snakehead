# error: 10:34: isinstance() of a Box[T] with IntBox, a class deriving from an instance of Box, is not supported yet where its type arguments are type parameters
"""In the generic class, whether a Box[T] is an IntBox is not answered yet."""


class Box[T]:
    def __init__(self, x: T) -> None:
        self.x = x

    def is_int(self, other: "Box[T]") -> bool:
        return isinstance(other, IntBox)


class IntBox(Box[int]):
    pass


print(IntBox(1).is_int(IntBox(2)))
