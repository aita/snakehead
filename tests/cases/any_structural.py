"""Any with the structural types and runtime type information: a subclass's object in an Any
narrows to its base (the descriptor's ancestors), dataclasses and NamedTuples boxed, an
exception boxed, a Literal value boxed as its type's, type(x) of a narrowed object, and an
overloaded function whose implementation returns Any."""
from dataclasses import dataclass, field
from typing import Any, Literal, NamedTuple, overload


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name


class Polygon(Shape):
    def __init__(self, name: str, sides: int) -> None:
        super().__init__(name)
        self.sides = sides


class Square(Polygon):
    def __init__(self) -> None:
        super().__init__("square", 4)


@dataclass(order=True)
class Version:
    major: int
    minor: int
    tags: list[str] = field(default_factory=list)


@dataclass
class Release(Version):
    title: str = ""


class Span(NamedTuple):
    label: str
    parts: list[int]


class Oops(Exception):
    pass


Mode = Literal["r", "w"]


def classify(v: Any) -> str:
    # the most derived first: each test is one descriptor subtype test
    if isinstance(v, Square):
        return f"Square({v.sides})"
    if isinstance(v, Polygon):
        return f"Polygon({v.name}, {v.sides})"
    if isinstance(v, Shape):
        return f"Shape({v.name})"
    if isinstance(v, Release):
        return f"Release({v.title}, {v.major}.{v.minor})"
    if isinstance(v, Version):
        return f"Version({v.major}.{v.minor})"
    if isinstance(v, Span):
        return f"Span({v.label}, {len(v.parts)})"
    if isinstance(v, Oops):
        return "Oops"
    if isinstance(v, str):
        return "str " + v
    return "other"


def shape_name(v: Any) -> str:
    if isinstance(v, Shape):
        return type(v).__name__ + " " + v.name
    return "-"


@overload
def parse(text: str, as_int: Literal[True]) -> int: ...
@overload
def parse(text: str, as_int: Literal[False]) -> str: ...
def parse(text: str, as_int: bool) -> Any:
    if as_int:
        return int(text)
    return text


def mode_of(m: Mode) -> Any:
    return m


def main() -> None:
    things: list[Any] = [Square(), Polygon("tri", 3), Shape("dot"), Version(1, 2), Release(2, 0, ["x"], "big"),
                         Span("s", [1, 2, 3]), Oops(), "text", 4]
    for t in things:
        print(classify(t))
    print(shape_name(things[0]), shape_name(things[1]), shape_name(things[3]))

    keep: Any = None
    first = things[0]
    if isinstance(first, Polygon):
        print("a polygon of", first.sides)
        keep = first   # a narrowed Any stored as Any again: still a Square
    print(classify(keep))

    v: Any = Release(3, 1)
    if isinstance(v, Version):
        print(v.major, v.tags, v == Release(3, 1))

    m = mode_of("w")
    if isinstance(m, str):
        print("mode", m)

    n = parse("41", True)
    s = parse("41", False)
    print(n + 1, s + "!")


if __name__ == "__main__":
    main()
