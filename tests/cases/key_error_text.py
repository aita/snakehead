"""A missing key's KeyError shows the key as its type writes it, whatever the key is; a key made for
the lookup alone lives in its function's frame, which the exception outlives."""
from dataclasses import dataclass
from enum import Enum, IntEnum


class Color(Enum):
    RED = 1
    BLUE = 2


class Level(IntEnum):
    LOW = 1
    HIGH = 2


@dataclass(frozen=True)
class Spot:
    x: int
    tag: str


class Named:
    def __init__(self, name: str) -> None:
        self.name = name

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Named) and self.name == other.name

    def __hash__(self) -> int:
        return hash(self.name)

    def __repr__(self) -> str:
        return f"<{self.name}>"


def enums(d: dict[Color, int], e: dict[Level, int]) -> None:
    try:
        print(d[Color.BLUE])
    except KeyError as k:
        print(k, repr(k), len(k.args))
    try:
        del e[Level.HIGH]
    except KeyError as k:
        print(k, repr(k))


def spots(d: dict[Spot, int]) -> int:
    return d[Spot(2, "é")]


def deeper(n: int) -> int:
    xs = [n + i for i in range(20)]
    return sum(xs) if n == 0 else deeper(n - 1)


def objects() -> None:
    try:
        print(spots({Spot(1, "a"): 1}))
    except KeyError as k:
        print(deeper(20))
        print(k, repr(k))
    d = {Named("a"): 1}
    try:
        print(d.pop(Named("b")))
    except KeyError as k:
        print(deeper(20))
        print(k)
    s = {Spot(1, "a")}
    try:
        s.remove(Spot(3, "c"))
    except KeyError as k:
        print(k)


def bytes_and_enum_tuples() -> None:
    b = {b"a": 1}
    try:
        print(b[b"\xff"])
    except KeyError as k:
        print(k)
    t = {(Color.RED, 1): 1}
    try:
        print(t[(Color.BLUE, 2)])
    except KeyError as k:
        print(k)


enums({Color.RED: 1}, {Level.LOW: 1})
objects()
bytes_and_enum_tuples()
