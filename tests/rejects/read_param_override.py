# error: 11:5: B.add overrides A.add, one of which has a parameter of Iterable, Sequence or Mapping: not supported yet with other parameter types
from collections.abc import Iterable


class A:
    def add(self, xs: Iterable[int]) -> int:
        return sum(xs)


class B(A):
    def add(self, xs: list[int]) -> int:
        return 0


print(B().add([1]))
