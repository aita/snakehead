# error: 4:5: TypeVar("T") has one constraint
from typing import TypeVar

T = TypeVar("T", str)
