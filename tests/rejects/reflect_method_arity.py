# error: 12:9: reflect.method() takes at most 4 parameter types (Method0 to Method4)
"""reflect.method() reads methods of up to 4 parameters (Method0 to Method4)."""
from snakehead import reflect


class C:
    def f(self, a: int, b: int, c: int, d: int, e: int) -> int:
        return a


def g(c: C) -> None:
    m = reflect.method(c, "f", int, int, int, int, int, int)
