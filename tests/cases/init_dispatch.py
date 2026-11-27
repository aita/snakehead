"""A method a subclass overrides, called while a base class's __init__ runs, runs the override,
as CPython runs it: every class with an __init__ is made in two phases, so the object
has its own class's C++ dynamic type before any __init__ runs. Called on self, through a
function self is passed to, a closure capturing self, an implicit dunder call (str()), from a
dataclass's __post_init__, and down a chain whose middle class calls super().__init__ late.
Also the super().__init__ arguments and initial values the one-phase constructor rejected."""
from dataclasses import dataclass


class Base:
    def __init__(self) -> None:
        self.name = ""
        self.name = self.describe()

    def describe(self) -> str:
        return "base"


class Derived(Base):
    def describe(self) -> str:
        return "derived"


def label_of(w: "Widget") -> str:
    return "widget of " + w.kind()


class Widget:
    def __init__(self, n: int) -> None:
        self.n = n
        self.label = ""
        self.size = 0
        self.label = label_of(self)

        def grow(k: int) -> int:
            return self.scale() * k

        self.size = grow(n)

    def kind(self) -> str:
        return "plain"

    def scale(self) -> int:
        return 1


class BigWidget(Widget):
    def kind(self) -> str:
        return "big"

    def scale(self) -> int:
        return 10


class Named:
    def __init__(self) -> None:
        self.text = ""
        self.text = "<" + str(self) + ">"

    def __str__(self) -> str:
        return "named"


class Special(Named):
    def __str__(self) -> str:
        return "special"


@dataclass
class Shape:
    name: str
    area: float = 0.0

    def __post_init__(self) -> None:
        self.area = self.compute()

    def compute(self) -> float:
        return 0.0


@dataclass
class Square(Shape):
    side: float = 1.0

    def compute(self) -> float:
        return self.side * self.side


class Circle(Shape):
    def compute(self) -> float:
        return 3.0


class Root:
    def __init__(self) -> None:
        self.tag = ""
        self.tag = self.kind()

    def kind(self) -> str:
        return "root"


class Middle(Root):
    def __init__(self, k: str) -> None:
        self.k = k
        super().__init__()

    def kind(self) -> str:
        return "middle " + self.k


class Leaf(Middle):
    def kind(self) -> str:
        return "leaf " + self.k


def grow_list(xs: list[int]) -> int:
    xs.append(1)
    return len(xs)


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.n = xs[0] + grow_list(xs)


class Counted:
    def __init__(self, n: int) -> None:
        self.n = n


class FromOrder(Counted):
    def __init__(self, xs: list[int]) -> None:
        super().__init__(xs[0] + grow_list(xs))


class FromComprehension(Counted):
    def __init__(self, xs: list[int]) -> None:
        super().__init__(len([x for x in xs]))


def main() -> None:
    print(Derived().name, Base().name)
    big = BigWidget(3)
    plain = Widget(3)
    print(big.label, big.size, plain.label, plain.size)
    print(Special().text, Named().text)
    print(Square("sq", side=3.0).area, Circle("c").area, Shape("s").area)
    print(Leaf("x").tag, Middle("y").tag, Root().tag)
    print(Box([1, 2]).n, FromOrder([1, 2]).n, FromComprehension([1, 2]).n)


if __name__ == "__main__":
    main()
