# error: 6:12: xs is a parameter of Iterable[T], which has no len(): take a Sequence[T], or make a list of it
from collections.abc import Iterable


def size(xs: Iterable[int]) -> int:
    return len(xs)


print(size([1]))
