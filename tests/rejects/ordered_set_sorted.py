# error: 30:22: outer with objects of V is not supported yet: its body uses sorted() of its T, which only the built-in types have here (sort a list of a set's: sorted(list(xs)))
from snakehead.types import Ordered


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, other: "V") -> bool:
        return self.n < other.n

    def __le__(self, other: "V") -> bool:
        return self.n <= other.n

    def __gt__(self, other: "V") -> bool:
        return self.n > other.n

    def __ge__(self, other: "V") -> bool:
        return self.n >= other.n


def middle[T: Ordered](xs: set[T]) -> T:
    return sorted(xs)[0]


def outer[T: Ordered](xs: set[T]) -> T:
    return middle(xs)


print(outer({1, 2}), outer({V(1), V(2)}).n)
