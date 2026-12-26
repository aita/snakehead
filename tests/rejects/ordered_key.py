# error: 31:7: by with objects of V is not supported yet: its body uses a key of its K, which only the built-in types have here (a key is an int, a float, a str, a bool or a tuple of those; sort the objects themselves by their <)
# A key of a class of the program is refused in a generic body as it is outside one: the keys were compared by their addresses
from collections.abc import Callable

from snakehead.types import Ordered


class V:
    def __init__(self, n: int) -> None:
        self.n = n

    def __lt__(self, o: "V") -> bool:
        return self.n < o.n

    def __le__(self, o: "V") -> bool:
        return self.n <= o.n

    def __gt__(self, o: "V") -> bool:
        return self.n > o.n

    def __ge__(self, o: "V") -> bool:
        return self.n >= o.n


def by[T, K: Ordered](xs: list[T], key: Callable[[T], K]) -> list[T]:
    return sorted(xs, key=key)


print(by([2, 1, 3], lambda n: -n))
# the same body, of a class
print(by([2, 1, 3], lambda n: V(n)))
