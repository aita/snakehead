# error: 6:5: __init__ with a parameter of Iterable, Sequence or Mapping is not supported yet: take a list or a dict
from collections.abc import Iterable


class A:
    def __init__(self, xs: Iterable[int]) -> None:
        self.n = sum(xs)


print(A([1]).n)
