# SPDX-License-Identifier: MIT
# The signatures dynsigs.py calls from dynamic code
from collections.abc import Callable, Iterator
from typing import Literal, NamedTuple


class N(NamedTuple):
    a: int
    b: str


class C:
    def __init__(self, n: int) -> None:
        self.n = n
        self.words: tuple[str, ...] = ("w", str(n))

    def __repr__(self) -> str:
        return f"C({self.n})"

    def pairs(self, *more: tuple[int, str]) -> list[tuple[int, str]]:
        return [(self.n, "n"), *more]

    @property
    def rows(self) -> list[list[int]]:
        return [[self.n], []]


def add(x: int) -> int:
    return x + 1


class Calls:
    @property
    def f(self) -> Callable[[int], int]:
        return add


def join(first: str, *rest: str) -> str:
    out = first
    for r in rest:
        out += "/" + r
    return out


def objects(*xs: C) -> int:
    n = 0
    for x in xs:
        n += x.n
    return n


def getopt(args: list[str], short: str, long: tuple[str, ...] = ()) -> tuple[list[tuple[str, str]], list[str]]:
    return [(short, a) for a in args if a.startswith("-")], [a for a in args if not a.startswith("-")]


def options(args: list[str]) -> list[tuple[str, str]]:
    return [("-a", a) for a in args]


def nested(xs: list[list[int]]) -> list[list[int]]:
    return [[x + 1 for x in row] for row in xs]


def mixed(xs: list[tuple[int, list[str]]]) -> list[tuple[int, list[str]]]:
    return xs


def maybe(xs: list[int] | None) -> list[int] | None:
    return None if xs is None or len(xs) == 0 else xs


def pair(p: tuple[int, str] | None) -> tuple[int, str] | None:
    return p


def words(xs: tuple[str, ...]) -> tuple[str, ...]:
    return xs


def level(x: Literal["low", "high"]) -> Literal["low", "high"]:
    return x


def either(xs: list[int | str]) -> list[int | str]:
    return xs


def named() -> N:
    return N(1, "b")


def lists() -> Iterator[list[int]]:
    yield [1, 2]
    yield []


def tuples() -> Iterator[tuple[int, list[str]]]:
    yield 1, ["a"]
