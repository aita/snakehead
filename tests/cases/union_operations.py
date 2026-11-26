"""Unions used before narrowing (== and != of unions of int, str, bool, None and plain Enums),
and augmented assignments to narrowed fields."""

from dataclasses import dataclass
from enum import Enum


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass
class Tagged:
    tag: int | str | None
    items: list[int | str]


class Node:
    def __init__(self, name: str, next: "Node | None") -> None:
        self.name = name
        self.next = next


class Counter:
    def __init__(self) -> None:
        self.count: int | None = None
        self.label: int | str = 0
        self.head: Node | None = None

    def bump(self) -> None:
        if self.count is None:
            self.count = 0
        self.count += 1
        self.count *= 2

    def relabel(self) -> None:
        if isinstance(self.label, str):
            self.label += "!"
        else:
            self.label += 10

    def drop_first(self) -> str:
        if self.head is not None:
            name = self.head.name
            self.head = self.head.next
            return name
        return "-"


def same(a: int | str, b: int | str) -> bool:
    return a == b


def describe(k: int | str | None) -> str:
    if k == None:   # noqa: E711
        return "none"
    if k == 0 or k == "zero":
        return "zero"
    if k != 1:
        return "other"
    return "one"


def main() -> None:
    print(same(1, 1), same(1, "1"), same("a", "a"), same("a", "b"), same(2, 3))
    keys: list[int | str | None] = [None, 0, "zero", 1, "1", 5]
    print([describe(k) for k in keys])
    shade: Color | int = Color.RED
    print(shade == Color.RED, shade == Color.BLUE, shade == 1)
    flag: bool | str = True
    print(flag == True, flag == "True", flag != "x")   # noqa: E712
    c = Counter()
    c.bump()
    c.bump()
    print(c.count)
    c.relabel()
    print(c.label)
    c.label = "x"
    c.relabel()
    c.relabel()
    print(c.label)
    c.head = Node("a", Node("b", None))
    print(c.drop_first(), c.drop_first(), c.drop_first())
    a = Tagged(1, [1, "x"])
    print(a == Tagged(1, [1, "x"]), a == Tagged("1", [1, "x"]), a == Tagged(1, ["1", "x"]), a != Tagged(None, []))


if __name__ == "__main__":
    main()
