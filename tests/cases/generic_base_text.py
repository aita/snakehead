# SPDX-License-Identifier: MIT
# The text of a class that derives from an instance of a generic class: its __repr__ is the instance's, and shows what
# the type argument is, printed by the class itself, in a list, and by a base that knows nothing of it
from dataclasses import dataclass


@dataclass
class Rank:
    n: int


@dataclass
class Low:
    n: int


@dataclass
class Top:
    k: int


class Plain:
    def __repr__(self) -> str:
        return "Plain"


class Bag[T](Plain):
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def __repr__(self) -> str:
        return f"Bag({self.xs!r})"


class Ranks(Bag[Rank]):
    pass


class More(Ranks):
    pass


class Quiet(Bag[Low]):
    def __repr__(self) -> str:
        return "Quiet"


class Box[T](Top):
    def __init__(self, x: T) -> None:
        super().__init__(1)
        self.x = x

    def __repr__(self) -> str:
        return f"Box({[self.x]!r})"


class LowBox(Box[Low]):
    pass


def show(p: Plain) -> None:
    print(p, str(p), f"{p}")


def main() -> None:
    print(Ranks([Rank(1)]), [Ranks([Rank(2)])])
    show(More([Rank(3)]))
    show(Quiet([Low(4)]))
    show(Plain())
    ts: list[Top] = [LowBox(Low(5)), Top(6)]
    print(ts, ts[0])


main()
