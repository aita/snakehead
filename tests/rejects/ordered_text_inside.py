# error: 30:25: outer with objects of V is not supported yet: its body uses the text of one of its T, which only the built-in types have here (take the text as a function there: text: Callable[[T], str])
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


def middle[T: Ordered](xs: list[T]) -> str:
    return f"{max(xs)}"


def outer[T: Ordered](xs: list[T]) -> str:
    return middle(xs)


print(outer([1, 2, 3]), outer([V(1), V(2)]))
