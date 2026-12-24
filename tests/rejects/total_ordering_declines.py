# error: 19:7: Ni.__le__ may return NotImplemented for an object of Ni, and CPython would then call Ni.__ge__: not supported yet
from functools import total_ordering


@total_ordering
class Ni:
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, Ni) and self.n == o.n

    def __lt__(self, o: "Ni") -> bool:
        if self.n is None:
            return NotImplemented
        return o.n is not None and self.n < o.n


print(Ni(None) <= Ni(2))
