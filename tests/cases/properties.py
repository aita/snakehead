"""Read-only properties of script classes (@property): read as attributes, overridden by a
subclass's property (a virtual call through the base), in dataclasses and plain classes."""
from dataclasses import dataclass


@dataclass
class Rect:
    w: float
    h: float

    @property
    def area(self) -> float:
        return self.w * self.h

    @property
    def label(self) -> str:
        return f"{self.w}x{self.h}"


class Square(Rect):
    def __init__(self, s: float) -> None:
        super().__init__(s, s)

    @property
    def label(self) -> str:
        return "square " + str(self.w)


class Counter:
    def __init__(self) -> None:
        self.items: list[int] = []

    @property
    def total(self) -> int:
        return sum(self.items)

    @property
    def first(self) -> int | None:
        return self.items[0] if self.items else None

    @property
    def last(self) -> int:
        return self.items[-1]


shapes: list[Rect] = [Rect(2.0, 3.0), Square(4.0)]
for s in shapes:
    print(s.label, s.area)
print(shapes[0], shapes[0].area * 2)
c = Counter()
print(c.total, c.first)
c.items.append(5)
c.items.append(7)
print(c.total, c.first, c.last)
c2 = Counter()
try:
    print(c2.last)
except IndexError as e:
    print("IndexError", e)
