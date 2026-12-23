# error: 11:7: calling a static or class method of the generic class Box needs its type arguments here: Box[...].f
"""A static method of a generic class whose parameters do not name its type parameters."""


class Box[T]:
    @staticmethod
    def f(x: int) -> int:
        return x


print(Box.f(3))
