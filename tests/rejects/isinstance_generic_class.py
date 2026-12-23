# error: 14:15: A has no attribute v
# (isinstance() with a generic class says it is a Box, not of what: a stays an A)
class A:
    pass


class Box[T](A):
    def __init__(self, v: T) -> None:
        self.v = v


def f(a: A) -> None:
    if isinstance(a, Box):
        print(a.v)
