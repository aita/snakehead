"""A method's default that is a constant of its class: the value the name has when the def runs."""


class Walk:
    FIRST = 0
    LAST = -1
    RATIO = 0.5
    WHERE: int = 3

    def pick(self, xs: list[str], how: int = FIRST) -> str:
        return xs[how]

    def last(self, xs: list[str], *, how: int = LAST) -> str:
        return xs[how]

    def scale(self, n: float, by: float = RATIO, more: int = WHERE) -> float:
        return n * by + more


class Below(Walk):
    FIRST = 1


w = Walk()
print(w.pick(["a", "b", "c"]), w.pick(["a", "b", "c"], Walk.LAST), w.last(["a", "b", "c"]), w.scale(3.0))
print(Below().pick(["a", "b"]), Below.FIRST)
