"""Classes: how each kind becomes C++.

- a frozen dataclass of values is a value struct (an aggregate, operators as
  member operators, passed as const&);
- a dataclass is a heap object whose generated __init__ is its init_ (setting
  its fields), with the repr_() @dataclass generates when it is printed;
- every class with an __init__ is made in two phases: allocated whole, then
  its __init__ runs as the member init_ (snakehead::init(snakehead::make<Box>(), 3));
- a subclass without __init__ inherits its base's init_;
- a parameter named like a field: the field is this->x.
"""
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    x: float
    y: float

    def __add__(self, o: "P") -> "P":
        return P(self.x + o.x, self.y + o.y)

    def norm1(self) -> float:
        return abs(self.x) + abs(self.y)


@dataclass
class Item:
    count: int
    weight: float = 1.0


class Box:
    def __init__(self, size: int) -> None:
        self.size = size
        self.items: list[Item] = []
        self.opened = False


class Shelf:
    def __init__(self, n: int) -> None:
        self.boxes: list[Box] = []
        for i in range(n):
            self.boxes.append(Box(i + 1))
        self.total = n


class Base:
    def __init__(self, tag: int) -> None:
        self.tag = tag

    def describe(self) -> int:
        return self.tag * 10


class Derived(Base):
    def twice(self) -> int:
        return self.describe() * 2


class Cursor:
    def __init__(self) -> None:
        self.x = 0

    def move(self, x: int) -> int:
        self.x += x
        return self.x


def main() -> None:
    p = P(1.0, -2.0) + P(0.5, 0.5)
    print(p.x, p.y, p.norm1())
    b = Box(3)
    b.items.append(Item(2))
    b.items.append(Item(5, 0.25))
    print(b.size, len(b.items), b.items[1], b.opened)
    s = Shelf(3)
    print(s.total, s.boxes[2].size)
    print(Derived(4).twice())
    c = Cursor()
    c.move(3)
    print(c.move(4))


if __name__ == "__main__":
    main()
