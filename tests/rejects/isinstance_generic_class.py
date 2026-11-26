# error: 12:26: isinstance() with the generic class Box is not supported yet
class A:
    pass


class Box[T](A):
    def __init__(self, v: T) -> None:
        self.v = v


def f(a: A) -> bool:
    return isinstance(a, Box)
