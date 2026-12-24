# error: 9:7: T would be list[int], which does not meet its bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)
from snakehead.types import Ordered


def least[T: Ordered](a: T, b: T) -> T:
    return a if a < b else b


print(least([1], [2]))
