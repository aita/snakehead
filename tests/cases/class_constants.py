"""Constants of classes: numbers, strs, lists, dicts and other values, Final and ClassVar; read on
the class, through an object, `cls` and type(x), and given another value by a subclass."""
from dataclasses import dataclass
from enum import Enum
from typing import ClassVar, Final

LIMIT: Final = 10


class Color(Enum):
    RED = 1
    BLUE = 2


def noisy(what: str) -> list[int]:
    print("evaluated", what)
    return [len(what)]


print("before")


class Shape:
    sides = 0
    area_unit = "cm2"
    names = ["shape"]
    SCALE: Final = 1.5
    MASK: Final[int] = (1 << 4) - 1
    LABEL: Final = "sh"
    made = noisy("Shape")
    weights: ClassVar[dict[str, float]] = {"a": 1.0}
    note: ClassVar[str | None] = None
    pair = (1, "x")
    default_color = Color.RED
    big = LIMIT * 2
    double_sides = sides + 2
    all_names = names + [area_unit]
    squares = [i * i for i in range(big // 5)]

    def __init__(self) -> None:
        self.count = self.sides * 2
        self.seen = len(self.names)

    def describe(self) -> str:
        return f"{self.names[0]} {self.sides} {self.area_unit} {self.default_color.name} {self.note}"

    @classmethod
    def info(cls) -> str:
        return cls.names[-1] + str(cls.sides) + cls.LABEL

    @staticmethod
    def static() -> int:
        return Shape.sides + Shape.MASK


print("after")


class Triangle(Shape):
    sides = 3
    names = ["triangle", "tri"]
    default_color = Color.BLUE
    note = "three"


class Right(Triangle):
    names = Triangle.names + ["right"]
    area_unit = "mm2"


class Plain(Shape):
    pass


@dataclass
class Item:
    KINDS: ClassVar[tuple[str, ...]] = ("a", "b")
    TOP: ClassVar[Final[int]] = 9
    rate = 2.5
    names = ["item"]
    kind: str
    n: int = 1

    def ok(self) -> bool:
        return self.kind in self.KINDS and self.n < self.TOP


class Stack[T]:
    LIMIT = 3
    kind = "stack"

    def __init__(self) -> None:
        self.items: list[T] = []

    def push(self, x: T) -> bool:
        if len(self.items) >= self.LIMIT:
            return False
        self.items.append(x)
        return True


class AppError(Exception):
    code = 1
    text = "app"


class NotFound(AppError):
    code = 404
    text = "not found"


def make(n: int) -> Shape:
    print("make", n)
    return Right() if n else Plain()


def main() -> None:
    print(Shape.sides, Shape.area_unit, Shape.names, Shape.SCALE, Shape.MASK, Shape.LABEL, Shape.made)
    print(Shape.weights, Shape.note, Shape.pair, Shape.big, Shape.double_sides, Shape.all_names, Shape.squares)
    shapes: list[Shape] = [Shape(), Triangle(), Right(), Plain()]
    for s in shapes:
        print(s.describe(), s.count, s.seen, s.info(), type(s).names, type(s).sides)
    print(Triangle.sides, Right.names, Right.sides, Right.area_unit, Triangle().note, Shape.static())
    Shape.names.append("more")
    print(Plain.names, len(Plain().names), Triangle.names)
    Triangle().weights["b"] = 2.0
    print(Shape.weights)
    print(make(1).names, make(0).sides, make(1).SCALE)
    i = Item("a")
    print(i, i.ok(), Item("c", 2).ok(), Item.rate, i.names, Item.KINDS)
    st: Stack[int] = Stack()
    print([st.push(k) for k in range(5)], st.items, Stack.LIMIT, st.kind)
    errors: list[AppError] = [AppError("x"), NotFound("y")]
    for e in errors:
        print(type(e).__name__, e, e.code, e.text)


main()
print(Right().describe(), [t.sides for t in [Shape(), Triangle()]])
