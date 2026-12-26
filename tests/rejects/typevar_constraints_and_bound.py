# error: 4:5: TypeVar("T") has constraints and a bound
from typing import TypeVar

T = TypeVar("T", str, int, bound=int)
