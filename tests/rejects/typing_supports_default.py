# error: 5:7: a default of a parameter of SupportsFloat is not supported yet: take a float, or int | float
from typing import SupportsFloat


def f(x: SupportsFloat = 1) -> float:
    return float(x)


print(f(2))
