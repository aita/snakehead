# error: 15:16: super().__eq__() may give NotImplemented, which is supported only where a __eq__ returns it at once: write `return super().__eq__(other)`, or test here what Draft.__eq__ declines
class Draft:
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Draft) or self.n is None:
            return NotImplemented
        return self.n == other.n



class Named(Draft):
    def __eq__(self, other: object) -> bool:
        return super().__eq__(other) and isinstance(other, Named)


a = Named(None)
print(a == a)
