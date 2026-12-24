# error: 6:5: xs is a parameter of Sequence[T], which has no append
from collections.abc import Sequence


def grow(xs: Sequence[int]) -> None:
    xs.append(1)


grow([1])
