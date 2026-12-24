# SPDX-License-Identifier: MIT
"""isinstance() of a value held as a Protocol: it asks the object, which it narrows to its class."""

from typing import Protocol


class HasArea(Protocol):
    def area(self) -> int: ...


class Named(Protocol):
    name: str

    def area(self) -> int: ...


class Square:
    def __init__(self, side: int) -> None:
        self.side = side
        self.name = f"square {side}"

    def area(self) -> int:
        return self.side * self.side


class Tile(Square):
    def area(self) -> int:
        return 1


class Dot:
    def __init__(self) -> None:
        self.name = "dot"

    def area(self) -> int:
        return 0


class Box:
    def __init__(self, item: HasArea, spare: HasArea | None) -> None:
        self.item = item
        self.spare = spare

    def kind(self) -> str:
        if isinstance(self.item, Tile):
            return "tile"
        if isinstance(self.item, Square):
            return f"side {self.item.side}"
        return "no square"

    def spare_side(self) -> int:
        if isinstance(self.spare, Square):
            self.spare.side += 1
            return self.spare.side
        return -1


def side(s: HasArea) -> int:
    if isinstance(s, Square):
        return s.side
    return -s.area()


def many(*items: HasArea) -> list[int]:
    return [i.side for i in items if isinstance(i, Square)]


def pattern(s: HasArea) -> str:
    match s:
        case Tile():
            return "Tile"
        case Square(side=n):
            return f"Square {n}"
        case _:
            return "other"


def again(s: Named) -> int:
    # a Named as a HasArea: a value made from one made from the object
    return side(s)


def same(a: HasArea, b: Square) -> bool:
    return isinstance(a, Square) and a is b


def both(s: HasArea) -> str:
    if isinstance(s, (Tile, Dot)):
        return "tile or dot"
    if not isinstance(s, Square):
        return "other"
    s = Dot()
    return "a dot now" if isinstance(s, Dot) else "?"


def main() -> None:
    sq = Square(3)
    print(side(sq), side(Tile(4)), side(Dot()))
    print(many(sq, Dot(), Tile(7)), pattern(sq), pattern(Tile(1)), pattern(Dot()))
    print([Box(x, None).kind() for x in [Square(5), Tile(6)]], Box(Dot(), sq).kind())
    box = Box(Dot(), sq)
    print(box.spare_side(), sq.side, Box(sq, None).spare_side())
    print(again(sq), again(Dot()), same(sq, sq), same(Square(4), sq))
    print(both(sq), both(Dot()), both(Tile(2)))
    held: list[HasArea] = [sq, Dot(), Tile(8)]
    for h in held:
        if isinstance(h, Square) and h.side > 2:
            print(h.name)
    maybe: HasArea | None = held[0] if len(held) > 1 else None
    print(isinstance(maybe, Square), isinstance(maybe, Dot))


main()
