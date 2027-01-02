from collections.abc import Callable
from typing import Any
def rows(xs: list[list[int]]) -> int:
    return sum(len(x) for x in xs)
def add(xs: list[list[int]]) -> None:
    for x in xs:
        x.append(0)
def each(xs: list[list[int]], f: Callable[[], Any]) -> int:
    f()
    return sum(len(x) for x in xs)
def pairs(xs: list[tuple[list[int], str]]) -> None:
    for x, _ in xs:
        x.append(7)
class Keep:
    def __init__(self, xs: list[list[int]]) -> None:
        self.xs = xs
def deep(xs: list[list[list[int]]]) -> None:
    xs[0][0].append(9)
