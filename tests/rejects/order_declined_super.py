# error: 14:16: super().__lt__() may give NotImplemented, which Draft.__lt__ raises TypeError for where it is called by name: not supported (test here what it declines, or give the comparison a method of its own that both call)
class Draft:
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __lt__(self, other: "Draft") -> bool:
        if self.n is None or other.n is None:
            return NotImplemented
        return self.n < other.n


class Named(Draft):
    def __lt__(self, other: Draft) -> bool:
        return super().__lt__(other)


print(Named(1) < Named(2))
