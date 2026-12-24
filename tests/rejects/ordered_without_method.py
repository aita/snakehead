# error: 14:1: T would be V, which does not meet its bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)
from snakehead.types import Ordered


class V:
    def __lt__(self, other: "V") -> bool:
        return False


def least[T: Ordered](a: T, b: T) -> T:
    return a if a < b else b


least(V(), V())
