# error: 5:16: SupportsInt is supported only as the whole type of a parameter of a module's function or a method (not __init__), in typed code: write int, float or int | float
from typing import SupportsInt


def f(xs: list[SupportsInt]) -> int:
    return sum([int(x) for x in xs])


print(f([1, 2.5]))
