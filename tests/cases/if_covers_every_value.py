"""Tests that cover every value, an if and its elifs or one if after another, need no else: the function's end is not
reached, and what each branch assigns is assigned (types.md, "Literal")."""

from enum import Enum, IntEnum
from typing import Literal, Never, assert_never


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


class Level(IntEnum):
    LOW = 1
    HIGH = 2


def by_eq(c: Color) -> str:
    if c == Color.RED:
        return "r"
    elif c == Color.GREEN:
        return "g"
    elif c == Color.BLUE:
        return "b"


def by_is(c: Color) -> int:
    if c is Color.RED:
        return 1
    if c is Color.GREEN:
        return 2
    if c is Color.BLUE:
        return 3


def by_in(c: Color) -> int:
    if c in (Color.RED, Color.GREEN):
        return 1
    elif c is Color.BLUE:
        return 3


def level(v: Level) -> str:
    if v is Level.LOW:
        return "low"
    elif v is Level.HIGH:
        return "high"


def lit(m: Literal["r", "w"]) -> int:
    if m == "r":
        return 1
    elif m == "w":
        return 2


def flag(b: bool) -> int:
    if b is True:
        return 1
    elif b is False:
        return 0


def truth(b: bool) -> int:
    if b:
        return 1
    elif not b:
        return 0


def union(v: int | str | list[int]) -> str:
    if isinstance(v, int):
        return "int"
    elif isinstance(v, str):
        return "str"
    elif isinstance(v, list):
        return "list"


def optional(v: str | None) -> str:
    if v is None:
        return "none"
    elif v is not None:
        return v


class A:
    pass


class B:
    pass


def objs(v: A | B) -> str:
    if isinstance(v, A):
        return "A"
    elif isinstance(v, B):
        return "B"


def nested(c: Color, b: bool) -> int:
    if b:
        if c is Color.RED:
            return 1
        elif c is Color.GREEN:
            return 2
        elif c is Color.BLUE:
            return 3
    else:
        return 0


def assigned(c: Color) -> str:
    if c is Color.RED:
        name = "red"
    elif c is Color.GREEN:
        name = "green"
    elif c is Color.BLUE:
        name = "blue"
    return name


def never(what: str) -> Never:
    raise AssertionError(what)


def with_never(c: Color) -> int:
    if c is Color.RED:
        return 1
    elif c is Color.GREEN:
        return 2
    elif c is Color.BLUE:
        return 3
    else:
        assert_never(c)


def with_own_never(v: int | str) -> int:
    if isinstance(v, int):
        return 1
    elif isinstance(v, str):
        return 2
    else:
        never("neither")


class Box:
    def __init__(self, c: Color) -> None:
        self.c = c
        if c is Color.RED:
            self.n = 1
        elif c is Color.GREEN:
            self.n = 2
        elif c is Color.BLUE:
            self.n = 3

    def of_field(self) -> str:
        if self.c is Color.RED:
            return "r"
        elif self.c is Color.GREEN:
            return "g"
        elif self.c is Color.BLUE:
            return "b"


class Node:
    def __init__(self, v: int | str, color: Color) -> None:
        self.v = v
        self.color = color

    def kind(self) -> str:
        if isinstance(self.v, int):
            return "int"
        elif isinstance(self.v, str):
            return "str"


def through(n: Node, log: list[str]) -> str:
    if n.color == Color.RED:
        return "r"
    log.append("not red")
    if n.color != Color.GREEN:
        if n.color == Color.BLUE:
            return "b"
        return "?"
    return "g"


def generic[T: (int, str)](x: T, c: Color) -> T:
    if c is Color.RED:
        return x
    elif c is Color.GREEN:
        return x + x
    elif c is Color.BLUE:
        return x


def shared(v: int | str) -> str:
    def swap() -> None:
        nonlocal v
        v = "s" if isinstance(v, int) else 1

    swap()
    if isinstance(v, int):
        return "int"
    elif isinstance(v, str):
        return "str"


def loop(cs: list[Color]) -> str:
    for c in cs:
        if c is Color.RED:
            continue
        elif c is Color.GREEN:
            return "green"
        elif c is Color.BLUE:
            break
        print("never")
    else:
        return "all red"
    return "blue"


def tried(c: Color, s: str) -> int:
    try:
        if c is Color.RED:
            return int(s)
        elif c in (Color.GREEN, Color.BLUE):
            return 0
    except ValueError:
        return -1
    finally:
        print("done")


for c in Color:
    print(by_eq(c), by_is(c), by_in(c), nested(c, True), nested(c, False), assigned(c), with_never(c))
    print(Box(c).n, Box(c).of_field())
print(level(Level.LOW), level(Level.HIGH), lit("r"), lit("w"), flag(True), flag(False), truth(True), truth(False))
print(union(1), union("a"), union([1]), optional(None), optional("s"), objs(A()), objs(B()), with_own_never(3), with_own_never("s"))
print(Node(1, Color.RED).kind(), Node("", Color.RED).kind(), [through(Node(1, c), []) for c in Color])
print(generic(3, Color.GREEN), generic("a", Color.GREEN), generic(4, Color.BLUE), shared(1), shared("a"))
print(loop([Color.RED]), loop([Color.RED, Color.GREEN]), loop([Color.BLUE]), tried(Color.RED, "x"), tried(Color.RED, "5"), tried(Color.BLUE, "5"))
