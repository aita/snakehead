# error: 22:7: heapq.nsmallest with objects of V is not supported yet: of a standard module's functions only bisect's and operator's take a class for a type parameter bound by Ordered (sort the list, or compare two of them with <)
import heapq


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


print(heapq.nsmallest(1, [V(2), V(1)])[0].n)
