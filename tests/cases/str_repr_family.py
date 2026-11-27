"""__str__, __repr__ and __format__ as one family of virtual methods: str(), print,
f-strings and format() call the object's own class's methods, whatever the declared type."""
from dataclasses import dataclass
from enum import Enum


# the issue's repro: the base defines only __repr__, a subclass adds __str__; str(self) in the
# base's __init__ calls the subclass's __str__ while the base is being made
class Shown:
    def __init__(self) -> None:
        self.s = ""
        self.s = str(self)

    def __repr__(self) -> str:
        return "Shown()"


class Three(Shown):
    def __str__(self) -> str:
        return "three"


def as_text(x: Shown) -> str:
    return str(x)


# the base defines only __str__, a subclass adds __repr__
class Named:
    def __str__(self) -> str:
        return "named"


class Tagged(Named):
    def __repr__(self) -> str:
        return "Tagged()"


class Labelled(Tagged):
    def __str__(self) -> str:
        return "labelled"


def named_text(x: Named) -> str:
    return str(x) + " " + f"{x}" + " " + format(x, "")


def tagged_text(x: Tagged) -> str:
    return str(x) + " " + repr(x) + " " + f"{x!r} {x!s} {x}"


# both overridden at different levels of a three-level chain
class Root:
    def __repr__(self) -> str:
        return "Root()"


class Middle(Root):
    def __str__(self) -> str:
        return "middle"


class Leaf(Middle):
    def __repr__(self) -> str:
        return "Leaf()"


def root_text(x: Root) -> str:
    return f"{x} {x!r} {x!s} " + str(x) + " " + repr(x) + " " + format(x, "")


def show_root(x: Root) -> None:
    print(x)
    print([x])


# __format__ overridden, with a spec
class Money:
    def __init__(self, cents: int) -> None:
        self.cents = cents

    def __repr__(self) -> str:
        return f"Money({self.cents})"


class Euros(Money):
    def __format__(self, spec: str) -> str:
        if spec == "":
            return str(self)
        return f"EUR {self.cents / 100:{spec}}"

    def __str__(self) -> str:
        return f"{self.cents} cents"


def money_text(x: Money) -> str:
    return f"{x}|" + format(x) + "|" + format(x, "") + "|" + str(x)


def euros_text(x: Euros, spec: str) -> str:
    return f"{x:.2f}|{x:>10.1f}|" + format(x, ".3f") + "|" + format(x, spec) + f"|{x:{spec}}|{x}"


# a dataclass's generated __repr__, and a subclass adding __str__
@dataclass
class Point:
    x: int
    y: int


class Pixel(Point):
    def __str__(self) -> str:
        return f"pixel at {self.x},{self.y}"


def point_text(p: Point) -> str:
    return str(p) + " / " + repr(p) + " / " + f"{p}"


# an Enum: its own __str__ and __repr__ (an Enum with members has no subclasses)
class Color(Enum):
    RED = 1
    GREEN = 2

    def __repr__(self) -> str:
        return "<color " + self.name.lower() + ">"


class Shade(Enum):
    DARK = 1

    def __str__(self) -> str:
        return "dark shade"


def maybe(x: Root | None) -> None:
    print(x)
    print(str(x))
    print(f"{x}")


def maybe_named(x: Named | None) -> None:
    print(x, str(x), f"{x}")


def either(x: Root | int) -> None:
    print(x)
    print(str(x))
    print(f"{x}")


def main() -> None:
    t = Three()
    print(t.s)
    print(Shown().s)
    print(str(t), as_text(t), f"{t}")
    print(as_text(Shown()), str(Shown()), f"{Shown()}")

    print(named_text(Named()), "|", named_text(Tagged()), "|", named_text(Labelled()))
    print(tagged_text(Tagged()), "|", tagged_text(Labelled()))
    print([Tagged(), Labelled()])

    for r in [Root(), Middle(), Leaf()]:
        print(root_text(r))
        show_root(r)
    print([Root(), Middle(), Leaf()])

    m = Money(250)
    e = Euros(1999)
    print(money_text(m))
    print(money_text(e))
    print(euros_text(e, "8.1f"))
    print(e, [e])

    p = Point(1, 2)
    q = Pixel(3, 4)
    print(point_text(p))
    print(point_text(q))
    print(p, q, [p, q])

    print(Color.RED, str(Color.GREEN), repr(Color.RED), f"{Color.RED}", format(Color.GREEN, ""), [Color.RED])
    print(Shade.DARK, str(Shade.DARK), repr(Shade.DARK), f"{Shade.DARK}", format(Shade.DARK, ""), [Shade.DARK])

    maybe(None)
    maybe(Root())
    maybe(Middle())
    maybe(Leaf())
    maybe_named(None)
    maybe_named(Named())
    maybe_named(Labelled())
    either(3)
    either(Root())
    either(Leaf())


if __name__ == "__main__":
    main()
