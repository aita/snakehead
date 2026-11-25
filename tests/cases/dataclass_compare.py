"""Dataclass comparisons: frozen dataclasses (and unsafe_hash ones) as dict keys and set
elements, hashed by their fields as CPython does (field(hash=...), compare=False); `in` on
sets and dicts of them; @dataclass(order=True) (< <= > >= comparing the fields as tuples,
nested); eq=False (identity); == on dataclasses with set and union fields."""
from dataclasses import dataclass, field
from enum import Enum


class Suit(Enum):
    HEARTS = 1
    SPADES = 2


@dataclass(frozen=True)
class Card:
    rank: int
    suit: Suit


@dataclass(frozen=True)
class Cell:
    row: int
    col: int
    note: int = field(default=0, compare=False)   # neither compared nor hashed


@dataclass(frozen=True)
class Move:
    start: Cell
    end: Cell


@dataclass(unsafe_hash=True)
class Tag:
    name: str
    color: str = field(default="", hash=False)
    uses: int = field(default=0, compare=False)


@dataclass(order=True)
class Version:
    major: int
    minor: int = 0
    label: str = field(default="", compare=False)


@dataclass(order=True)
class Release:
    version: Version
    when: float


@dataclass(order=True, frozen=True)
class Stamp:
    day: int
    hour: float


@dataclass(eq=False)
class Handle:
    n: int


@dataclass
class Group:
    members: set[str]
    owner: int | str
    parent: "Group | None" = None


def main() -> None:
    hand = {Card(10, Suit.HEARTS), Card(1, Suit.SPADES), Card(10, Suit.HEARTS)}
    print(len(hand), Card(10, Suit.HEARTS) in hand, Card(2, Suit.HEARTS) in hand)
    seen: dict[Cell, str] = {Cell(0, 0, 1): "origin"}
    seen[Cell(0, 0, 2)] = "again"   # the same key: note is not compared
    seen[Cell(1, 2)] = "other"
    print(len(seen), seen[Cell(0, 0)], Cell(1, 2, 9) in seen, seen)
    moves = {Move(Cell(0, 0), Cell(0, 1)): 1}
    moves[Move(Cell(0, 0, 5), Cell(0, 1))] += 1
    print(moves, Move(Cell(1, 1), Cell(0, 0)) in moves)
    tags = {Tag("a", "red"), Tag("a", "blue"), Tag("b")}
    print(len(tags), Tag("a", "green") in tags, Tag("a", "red", 3) in tags, Tag("c") not in tags)
    by_tag: dict[Tag, int] = {}
    for t in [Tag("x"), Tag("y"), Tag("x", uses=4)]:
        by_tag[t] = by_tag.get(t, 0) + 1
    print(by_tag)

    v1 = Version(1, 2, "beta")
    v2 = Version(1, 10)
    print(v1 < v2, v1 <= v2, v1 > v2, v1 >= v2, v1 == Version(1, 2), v1 <= Version(1, 2), v1 < Version(1, 2))
    r1 = Release(v1, 0.5)
    r2 = Release(Version(1, 2, "rc"), 0.25)
    print(r1 < r2, r1 > r2, r1 >= Release(Version(1, 2), 0.5), Release(Version(0, 9), 9.0) < r1, r1 <= r1)
    s1 = Stamp(1, 0.5)
    nan = float("nan")
    print(s1 < Stamp(1, 0.75), s1 >= Stamp(0, 9.0), Stamp(1, nan) < s1, Stamp(1, nan) > s1, Stamp(1, nan) <= s1)

    h1 = Handle(1)
    h2 = Handle(1)
    print(h1 == h2, h1 == h1, h1 != h2, h1 in [h2], h1 in [h2, h1])

    g1 = Group({"ann", "bob"}, 1)
    g2 = Group({"bob", "ann"}, 1)
    g3 = Group({"ann"}, "1")
    print(g1 == g2, g1 == g3, Group({"ann"}, "x", g1) == Group({"ann"}, "x", g2), Group(set(), 1, g3) == Group(set(), 1, g1))


if __name__ == "__main__":
    main()
