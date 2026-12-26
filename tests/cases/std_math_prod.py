"""math.prod of ints and of floats, with a start."""
import math
from math import prod


def total(xs: list[int]) -> int:
    return prod(xs)


print(prod([1, 2, 3]), prod([1.5, 2.0]), prod(range(1, 25)), prod([2, 3], start=4), prod([2.0], start=3), total([]))
print(math.prod([x * x for x in (1, 2, 3)]), prod((0.5, 4.0)), prod((1, 1, 0)))
