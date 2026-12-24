# SPDX-License-Identifier: MIT
from functools import total_ordering


class Base:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Base) and self.n == other.n

    def __le__(self, other: "Base") -> bool:
        print("Base.le", end=" ")
        return self.n <= other.n


@total_ordering
class Mine(Base):
    pass


@total_ordering
class Pair[T]:
    def __init__(self, key: int, value: T) -> None:
        self.key = key
        self.value = value

    def __eq__(self, other: object) -> bool:
        return self is other

    def __lt__(self, other: "Pair[T]") -> bool:
        return self.key < other.key
