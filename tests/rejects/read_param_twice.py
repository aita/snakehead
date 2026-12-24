# error: 10:7: spread reads xs more than once, or gives it on: only a list, a tuple or an iterator can be given here yet: make a list of it, list(...)
from collections.abc import Iterable


def spread(xs: Iterable[int]) -> int:
    return max(xs) - min(xs)


print(spread([1, 2]))
print(spread(range(3)))
