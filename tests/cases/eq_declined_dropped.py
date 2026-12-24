# SPDX-License-Identifier: MIT
# A __eq__ called through super() may decline: its answer is a value like any other then, and says nothing of
# the comparison it is called in, unless a __eq__ returns it.


class Draft:
    def __init__(self, n: int | None) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Draft) or self.n is None:
            return NotImplemented
        return self.n == other.n


class Dropped(Draft):
    def __eq__(self, other: object) -> bool:
        super().__eq__(other)
        return False


class Asking(Draft):
    def __eq__(self, other: object) -> bool:
        self.ask(other)
        return self is not other

    def ask(self, other: object) -> None:
        if isinstance(other, Draft):
            super().__eq__(other)


class Chosen(Draft):
    def __eq__(self, other: object) -> bool:
        return super().__eq__(other) if isinstance(other, Chosen) else False


class Last(Draft):
    def __eq__(self, other: object) -> bool:
        return isinstance(other, Last) and super().__eq__(other)


def main() -> None:
    d = Dropped(None)
    print(d == d, d != d, d == Dropped(1), Dropped(1) == Dropped(1))
    a = Asking(None)
    print(a == a, a != a, a == Asking(None))
    c = Chosen(None)
    print(c == c, c != c, c == Chosen(None), c == Chosen(1), Chosen(1) == c, Chosen(1) == Chosen(1))
    e = Last(None)
    print(e == e, e != e, e == Last(None), e == Last(1), Last(1) == e, Last(1) == Last(1))
    print([d].count(d), a in [Draft(2), a], [Draft(1), c].index(c))


main()
