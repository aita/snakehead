# A function with a parameter typed as a Protocol (which stands for the class of the value a call
# passes) and other values typed as the Protocol, of other classes.
from typing import Protocol


class Bag:
    def __init__(self, items: list[int]) -> None:
        self.items = items
        self.unit = "item"

    def size(self) -> int:
        return len(self.items)


class Rope:
    def __init__(self, text: str) -> None:
        self.pad = 7
        self.text = text
        self.unit = "metre"

    def size(self) -> int:
        return len(self.text) * 2


class Sized2(Protocol):
    unit: str

    def size(self) -> int: ...


def measure(xs: list[Sized2], extra: Sized2) -> int:
    return sum(x.size() for x in xs) + extra.size()


def units(xs: list[Sized2], extra: Sized2) -> str:
    for x in xs:
        x.unit += "s"
    return " ".join([x.unit for x in xs] + [extra.unit])


def first(xs: list[Sized2], extra: Sized2) -> tuple[int, str]:
    return (xs[0].size(), xs[0].unit)


def larger[T: Sized2](xs: list[T], extra: Sized2) -> int:
    return max(xs[0].size(), xs[-1].size()) * 100 + extra.size()


def main() -> None:
    b = Bag([1, 2])
    print(measure([b, Rope("abc")], b), measure([Rope("abc"), b], b), measure([b, Rope("abc")], Rope("")))
    print(units([b, Rope("abc")], b), units([Rope("abc"), b], Rope("")))
    print(first([Rope("abc")], b), first([b], Rope("abc")))
    print(larger([b, Bag([])], Rope("x")), larger([Rope("abc")], b))


main()
