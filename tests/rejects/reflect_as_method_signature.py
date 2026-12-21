# error: 12:27: reflect.as_method() of a Callable[[int], int], which is not a Callable[[float], int]
"""reflect.as_method() of a method value of another signature: rejected when compiling."""
from snakehead import reflect


class C:
    def f(self, a: int) -> int:
        return a


def g(c: C) -> None:
    m = reflect.as_method(c.f, int, float)
