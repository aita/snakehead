# error: 7:12: Generic[...] names a type variable twice
from typing import Generic, TypeVar

T = TypeVar("T")


class Pair(Generic[T, T]):
    pass
