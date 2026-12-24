# error: 11:11: T would be A, which does not meet its bound Ordered (the types sorted() orders: int, float, str, bool, fixed-width numbers and tuples of int, float, str and bool)
import heapq


class A:
    def __lt__(self, other: "A") -> bool:
        return False


xs = [A(), A()]
print(len(heapq.nsmallest(1, xs)))
