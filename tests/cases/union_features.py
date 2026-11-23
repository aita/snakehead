"""Unions beyond locals: narrowing a field (of self or of a local) by `is not None` and
isinstance(), a local narrowed to some members passed as the smaller union, isinstance()
with a tuple of types, containers of unions printed, unions as dict keys and set elements.
At the end a field tested not None is set to None by a call before it is read
(AttributeError)."""
from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.next: Node | None = None
        self.value: int | str | None = None

    def describe(self) -> str:
        if self.next is not None:
            return self.name + "->" + self.next.name
        return self.name + "->end"

    def value_text(self) -> str:
        if isinstance(self.value, int):
            return "int " + str(self.value + 1)
        elif isinstance(self.value, str):
            return "str " + self.value.upper()
        return "nothing"

    def unlink(self) -> None:
        self.next = None


def show(x: int | str) -> str:
    if isinstance(x, int):
        return "number " + str(x)
    return "text " + x


def kind(x: int | str | float | None) -> str:
    if x is None:
        return "none"
    if isinstance(x, (int, float)):
        return "numeric " + str(x)
    return show(x)


def total(xs: list[int | str]) -> int:
    t = 0
    for x in xs:
        if isinstance(x, int):
            t += x
    return t


def first_word(n: Node) -> str:
    v = n.value
    if v is not None:
        return show(v)
    return "-"


def main() -> None:
    a = Node("a")
    b = Node("b")
    print(a.describe(), b.describe())
    a.next = b
    print(a.describe())
    a.value = 41
    b.value = "hi"
    print(a.value_text(), b.value_text(), Node("c").value_text())
    if a.next is not None and a.next.value is not None:
        print("next has", a.next.value)
    print(first_word(a), first_word(b), first_word(Node("z")))
    print(kind(3), kind(2.5), kind("s"), kind(None))
    mixed: list[int | str] = [1, "two", 3]
    print(mixed, total(mixed))
    maybe: list[int | None] = [None, 4]
    print(maybe, {"k": mixed})
    tags: dict[int | str, Color] = {1: Color.RED, "x": Color.BLUE}
    tags[2] = Color.BLUE
    print(tags[1], tags["x"], 2 in tags, "y" in tags, len(tags), tags)
    seen: set[str | int | None] = {1, "a", None}
    seen.add(1)
    seen.add("b")
    print(len(seen), None in seen, "a" in seen, 2 in seen)
    h = Holder(Spot(1))
    print(isinstance(h.p, int), Holder(2).p)
    if a.next is not None:
        a.unlink()
        print(a.next.name)


class Holder:
    # a union field of a value dataclass defined later: the dataclass is declared first
    def __init__(self, p: "Spot | int") -> None:
        self.p = p


@dataclass(frozen=True)
class Spot:
    x: int


if __name__ == "__main__":
    main()
