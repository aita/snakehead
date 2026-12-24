# error: 30:25: outer with objects of V is not supported yet: its body uses a sort of its T, which only the built-in types have here (compare two of them with < there)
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


def middle[T: Ordered](xs: list[T]) -> T:
    return sorted(xs)[len(xs) // 2]


def outer[T: Ordered](xs: list[T]) -> T:
    return middle(xs)


print(outer([1, 2, 3]), outer([V(1), V(2)]).n)
