"""Functions of any number, in a module that names no Fraction."""
from typing import SupportsFloat

from snakehead.types import Numeric


def poly[T: Numeric](x: T) -> T:
    return 3 - x * x + 2 * x - 1


def total[T: Numeric](xs: list[T], start: T) -> T:
    for x in xs:
        start = start + x
    return start


def ratio(a: SupportsFloat, b: SupportsFloat) -> float:
    return float(a) / float(b)
