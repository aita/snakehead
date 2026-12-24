# error: 9:13: expected Iterable[int], got set[int]
from collections.abc import Iterable


def total(xs: Iterable[int]) -> int:
    return sum(xs)


print(total({1, 2}))
