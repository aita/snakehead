"""An exception class whose __init__ takes values an Any cannot hold (review): it still
compiles; where its __init__ always calls super().__init__(...), args are what that call gives, as
in CPython; otherwise args stay () (a warning says so) and this program does not read them."""
from dataclasses import dataclass
from enum import Enum


@dataclass(frozen=True)
class Pos:
    line: int
    col: int


class Kind(Enum):
    LEX = 1
    PARSE = 2


class ParseError(Exception):
    def __init__(self, pos: Pos, expected: list[str]) -> None:
        self.pos = pos
        self.expected = expected


class KindError(Exception):
    def __init__(self, kind: Kind, where: tuple[int, int]) -> None:
        super().__init__(kind.name, where[0])
        self.kind = kind


def main() -> None:
    try:
        raise ParseError(Pos(1, 2), ["a", "b"])
    except ParseError as e:
        print(e.pos, e.expected)
    try:
        raise KindError(Kind.PARSE, (3, 4))
    except KindError as k:
        print(k.kind, k, repr(k), len(k.args))


main()
