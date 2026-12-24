# SPDX-License-Identifier: MIT
# functools.total_ordering: the orders made from each of the four, beside inherited ones, in a class below another's
# method, given to a T: Ordered, and what the order it is made from raises.
import functools
from dataclasses import dataclass
from functools import reduce, total_ordering

from snakehead.types import Ordered


@total_ordering
class ByLt:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        return isinstance(other, ByLt) and self.n == other.n

    def __lt__(self, other: "ByLt") -> bool:
        print("lt", end=" ")
        return self.n < other.n


@functools.total_ordering
class ByLe:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        return isinstance(other, ByLe) and self.n == other.n

    def __le__(self, other: "ByLe") -> bool:
        print("le", end=" ")
        return self.n <= other.n


@total_ordering
class ByGt:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        return isinstance(other, ByGt) and self.n == other.n

    def __gt__(self, other: "ByGt") -> bool:
        print("gt", end=" ")
        return self.n > other.n


@total_ordering
class ByGe:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        print("eq", end=" ")
        return isinstance(other, ByGe) and self.n == other.n

    def __ge__(self, other: "ByGe") -> bool:
        print("ge", end=" ")
        return self.n >= other.n


@total_ordering
@dataclass
class Version:
    major: int
    minor: int

    def __lt__(self, other: "Version") -> bool:
        return (self.major, self.minor) < (other.major, other.minor)


class Pre(Version):
    def __lt__(self, other: Version) -> bool:
        print("Pre.lt", end=" ")
        return (self.major, self.minor) <= (other.major, other.minor)


class Half:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Half) and self.n == other.n

    def __le__(self, other: "Half") -> bool:
        print("Half.le", end=" ")
        return self.n <= other.n


@total_ordering
class Whole(Half):
    def __lt__(self, other: Half) -> bool:
        print("Whole.lt", end=" ")
        return self.n < other.n


@total_ordering
class Inherits(Half):
    pass


@total_ordering
class Raises:
    def __eq__(self, other: object) -> bool:
        return self is other

    def __lt__(self, other: "Raises") -> bool:
        raise ValueError("no order")


def largest[T: Ordered](xs: list[T]) -> T:
    best = xs[0]
    for x in xs[1:]:
        if x > best:
            best = x
    return best


for i, j in [(1, 2), (2, 2), (3, 2)]:
    print(ByLt(i) < ByLt(j), ByLt(i) <= ByLt(j), ByLt(i) > ByLt(j), ByLt(i) >= ByLt(j))
    print(ByLe(i) < ByLe(j), ByLe(i) <= ByLe(j), ByLe(i) > ByLe(j), ByLe(i) >= ByLe(j))
    print(ByGt(i) < ByGt(j), ByGt(i) <= ByGt(j), ByGt(i) > ByGt(j), ByGt(i) >= ByGt(j))
    print(ByGe(i) < ByGe(j), ByGe(i) <= ByGe(j), ByGe(i) > ByGe(j), ByGe(i) >= ByGe(j))
    print(
        Whole(i) < Whole(j),
        Whole(i) <= Whole(j),
        Whole(i) > Whole(j),
        Whole(i) >= Whole(j),
    )
    print(
        Inherits(i) < Inherits(j),
        Inherits(i) <= Inherits(j),
        Inherits(i) > Inherits(j),
        Inherits(i) >= Inherits(j),
    )
vs = [Version(1, 2), Version(1, 10), Pre(1, 10), Version(0, 9)]
print(
    largest(vs),
    max(vs),
    sorted(vs),
    Pre(1, 1) >= Version(1, 1),
    Version(1, 1) >= Pre(1, 1),
)
print(largest([ByLe(4), ByLe(7)]).n, reduce(lambda a, b: a if a >= b else b, vs))
try:
    print(Raises() >= Raises())
except ValueError as e:
    print(e)
