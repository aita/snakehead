"""Classes beyond the first slice: __post_init__, __eq__ and __hash__ of one's own (objects as
dict keys and set elements), == on dataclasses with list, dict and object fields, `in`,
index(), count() and remove() on lists of dataclasses, __str__ and __repr__ in frozen
dataclasses. The last line removes a dataclass a list does not hold (ValueError)."""
from dataclasses import dataclass


@dataclass
class Item:
    name: str
    tags: list[str]
    qty: int = 1

    def __post_init__(self) -> None:
        self.name = self.name.strip().lower()
        if self.qty < 1:
            self.qty = 1


@dataclass
class Bag:
    items: list[Item]
    counts: dict[str, int]
    owner: Item | None = None


class Key:
    def __init__(self, a: int, b: str) -> None:
        self.a = a
        self.b = b

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Key):
            return NotImplemented
        return self.a == other.a and self.b == other.b

    def __hash__(self) -> int:
        return self.a * 31 + len(self.b)


@dataclass
class Point:
    x: int
    y: int

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Point):
            return NotImplemented
        return self.x + self.y == other.x + other.y   # equal by the sum

    def __hash__(self) -> int:
        return self.x + self.y


@dataclass(frozen=True)
class Money:
    cents: int

    def __str__(self) -> str:
        return "$" + str(self.cents // 100) + "." + str(self.cents % 100).zfill(2)

    def __repr__(self) -> str:
        return "Money(" + str(self.cents) + ")"


def main() -> None:
    a = Item("  Apple ", ["red"], 0)
    print(a, a.name, a.qty)
    b = Item("apple", ["red"])
    c = Item("apple", ["green"])
    print(a == b, a == c, a != c)
    bag1 = Bag([a, c], {"x": 1})
    bag2 = Bag([b, Item("APPLE", ["green"])], {"x": 1})
    bag3 = Bag([b], {"x": 2})
    print(bag1 == bag2, bag1 == bag3, bag1 == Bag([a, c], {"x": 1}, a))
    items = [a, c]
    print(b in items, Item("pear", []) in items, Item("pear", []) not in items)
    print(items.index(Item("apple", ["green"])), items.count(b), items.count(Item("x", [])))
    items.remove(Item("apple", ["red"]))
    print(items)
    k1 = Key(1, "a")
    print(k1 == Key(1, "a"), k1 == Key(2, "a"), k1 != Key(1, "b"))
    seen: dict[Key, str] = {k1: "first"}
    seen[Key(1, "a")] = "again"
    seen[Key(2, "b")] = "other"
    print(len(seen), seen[Key(1, "a")], Key(2, "b") in seen)
    pts: set[Point] = {Point(1, 2), Point(2, 1), Point(0, 5)}
    print(len(pts), Point(3, 0) in pts, Point(1, 1) in pts, Point(1, 2) == Point(3, 0))
    m = Money(1234)
    print(m, repr(m), str(m), f"{m}", [m, Money(5)])
    items.remove(Item("pear", []))


if __name__ == "__main__":
    main()
