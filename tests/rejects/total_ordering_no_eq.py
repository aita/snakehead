# error: 5:2: functools.total_ordering of A, which has no __eq__, is not supported yet: the orders it adds compare with ==, so write one
from functools import total_ordering


@total_ordering
class A:
    def __lt__(self, other: "A") -> bool:
        return False


print(A() >= A())
