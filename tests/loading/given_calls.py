# SPDX-License-Identifier: MIT
"""Typed code that takes functions, and gives them to functions that call them (plugins/given_functions.py)."""
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from functools import reduce


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def by_key(xs: list[str], f: Callable[[str], int]) -> list[str]:
    return sorted(xs, key=f)


def in_place(xs: list[int], f: Callable[[int], float]) -> list[int]:
    ys = list(xs)
    ys.sort(key=f, reverse=True)
    return ys


def least(ps: list[P], f: Callable[[P], int]) -> int:
    return min(ps, key=f).n


def mapped(xs: list[int], f: Callable[[int], str]) -> list[str]:
    return list(map(f, xs))


def kept(xs: list[int], f: Callable[[int], bool]) -> list[int]:
    return list(filter(f, xs))


def folded(xs: list[int], f: Callable[[int, int], int]) -> int:
    return reduce(f, xs)


def each(xs: list[int], f: Callable[[int], None]) -> None:
    for x in xs:
        f(x)


def lazily(xs: list[int], f: Callable[[int], int]) -> Iterator[int]:
    for x in xs:
        yield f(x)


def given(f: Callable[[Callable[[int], int]], int]) -> int:
    return f(lambda x: x + 1)


def made(n: int) -> Callable[[int], int]:
    return lambda x: x * n


def zero(x: int) -> int:
    return 0


class Hooks:
    def __init__(self) -> None:
        self.on: Callable[[int], int] = zero
        self.maybe: Callable[[int], int] | None = None

    def run(self, n: int) -> str:
        f = self.maybe
        return f"{self.on(n)} {'-' if f is None else str(f(n))}"


def by_pair(xs: list[tuple[str, int]], f: Callable[[tuple[str, int]], int]) -> list[tuple[str, int]]:
    return sorted(xs, key=f)


def text_key(xs: list[int], f: Callable[[int], str]) -> list[int]:
    return sorted(xs, key=f)


def back(f: Callable[[int], int]) -> Callable[[int], int]:
    return f


def many(
    p0: int, p1: int, p2: int, p3: int, p4: int, p5: int, p6: int, p7: int, p8: int, p9: int,
    p10: int, p11: int, p12: int, p13: int, p14: int, p15: int = 15, p16: int = 16, p17: int = 17, p18: int = 18, p19: int = 19,
) -> int:
    return p0 * 0 + p1 * 1 + p2 * 2 + p3 * 3 + p4 * 4 + p5 * 5 + p6 * 6 + p7 * 7 + p8 * 8 + p9 * 9 + p10 * 10 + p11 * 11 + p12 * 12 + p13 * 13 + p14 * 14 + p15 * 15 + p16 * 16 + p17 * 17 + p18 * 18 + p19 * 19


@dataclass
class Settings:
    f0: int = 0
    f1: int = 1
    f2: int = 2
    f3: int = 3
    f4: int = 4
    f5: int = 5
    f6: int = 6
    f7: int = 7
    f8: int = 8
    f9: int = 9
    f10: int = 10
    f11: int = 11
    f12: int = 12
    f13: int = 13
    f14: int = 14
    f15: int = 15
    f16: int = 16
    f17: int = 17
    tags: list[str] = field(default_factory=list)


class Table:
    def put(self, c0: str, c1: str, c2: str, c3: str, c4: str, c5: str, c6: str, c7: str, c8: str, c9: str, c10: str, c11: str, c12: str, c13: str, c14: str, c15: str, c16: str) -> str:
        return c0 + c1 + c2 + c3 + c4 + c5 + c6 + c7 + c8 + c9 + c10 + c11 + c12 + c13 + c14 + c15 + c16
