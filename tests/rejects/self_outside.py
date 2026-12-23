# error: 6:10: Self type is only allowed in annotations within class definition (in an Enum's method it is not supported yet)
"""mypy: Self type is only allowed in annotations within class definition."""
from typing import Self


def f(x: Self) -> None:
    pass


f(1)
