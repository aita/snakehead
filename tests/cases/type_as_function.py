# SPDX-License-Identifier: MIT
# int, float, str, bool and a class given for a Callable whose result is a type parameter to infer
from collections import defaultdict
from collections.abc import Callable
from dataclasses import dataclass

from snakehead.types import Ordered


@dataclass
class Name:
    text: str


class Box[T]:
    def __init__(self, make: Callable[[str], T]) -> None:
        self.make = make

    def of(self, text: str) -> T:
        return self.make(text)


def read_all[T](parse: Callable[[str], T], text: str) -> list[T]:
    return [parse(x) for x in text.split()]


def best[T: Ordered](text: str, parse: Callable[[str], T]) -> T:
    return max(read_all(parse, text))


def convert[S, T](xs: list[S], f: Callable[[S], T]) -> list[T]:
    return [f(x) for x in xs]


def first[S, T](f: Callable[[S], T], xs: list[S]) -> T:
    return f(xs[0])


def make[T](f: Callable[[], T]) -> T:
    return f()


def maybe[T](text: str, f: Callable[[str], T] | None) -> T | None:
    return None if f is None else f(text)


print(
    read_all(int, "1 2 3"),
    read_all(float, "1 2.5"),
    read_all(str, "a b"),
    read_all(bool, "x"),
)
print(
    read_all(Name, "ann bob"),
    best("3 20 1", int),
    best("3 20 1", str),
    best("3 20.5", float),
)
print(
    convert([1.5, -2.5], int),
    convert(["1", "2"], float),
    convert([1, 0], bool),
    convert([1, 2], str),
)
print(
    first(int, ["7"]),
    first(float, [3]),
    first(str, [2.0]),
    make(int),
    make(float),
    make(str) == "",
)
print(Box(int).of("12"), Box(float).of("1e3"), maybe("4", int))
counts = defaultdict(int, {"a": 1})
counts["b"] += 2
print(dict(counts))
try:
    read_all(int, "1 x")
except ValueError as e:
    print(e)
