# error: 11:11: T would be A, which does not meet its bound Ordered (int, float, str, bool, fixed-width numbers, tuples of int, float, str and bool, and classes with __lt__, __le__, __gt__ and __ge__)
import heapq


class A:
    def __lt__(self, other: "A") -> bool:
        return False


xs = [A(), A()]
print(len(heapq.nsmallest(1, xs)))
