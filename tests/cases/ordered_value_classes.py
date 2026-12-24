"""Value classes (frozen dataclasses) with orders of their own, given for a T: Ordered, max(), min() and sorted()."""
from dataclasses import dataclass
from functools import total_ordering

from snakehead.types import Ordered


@dataclass(frozen=True)
class P:
    n: int

    def __lt__(self, o: "P") -> bool:
        return self.n > o.n

    def __le__(self, o: "P") -> bool:
        return self.n >= o.n

    def __gt__(self, o: "P") -> bool:
        return self.n < o.n

    def __ge__(self, o: "P") -> bool:
        return self.n <= o.n


@total_ordering
@dataclass(frozen=True)
class Q:
    n: int

    def __lt__(self, o: "Q") -> bool:
        return self.n > o.n


def largest[T: Ordered](xs: list[T]) -> T:
    best = xs[0]
    for x in xs:
        if x > best:
            best = x
    return best


def three[T: Ordered](a: T, b: T) -> tuple[bool, bool, bool, bool]:
    return a < b, a <= b, a >= b, a == b


ps, qs = [P(1), P(3), P(2)], [Q(1), Q(3), Q(2)]
print(largest(ps), largest(qs), max(ps), min(qs), sorted(ps), sorted(qs), max(P(1), P(2)), min(Q(1), Q(2)))
print(three(P(1), P(2)), three(Q(1), Q(1)), P(1) < P(2), Q(1) <= Q(2))
