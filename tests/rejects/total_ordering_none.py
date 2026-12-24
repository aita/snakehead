# error: 5:2: A must define at least one ordering operation: < > <= >= (CPython raises ValueError)
from functools import total_ordering


@total_ordering
class A:
    def __eq__(self, other: object) -> bool:
        return True


print(A() == A())
