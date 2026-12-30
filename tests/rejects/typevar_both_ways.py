# error: 4:5: TypeVar("T") is both covariant and contravariant
from typing import TypeVar

T = TypeVar("T", covariant=True, contravariant=True)
