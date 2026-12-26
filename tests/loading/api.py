"""What the program gives the modules it loads (snakehead.build names it in register=)."""
from __future__ import annotations

from dataclasses import dataclass

calls: list[str] = []
LIMIT = 10
SCALE = 2.5


class Base:
    """A class of the program's, made and called by a plug-in."""

    def __init__(self, n: int) -> None:
        self.n = n

    def twice(self) -> int:
        return self.n * 2


@dataclass
class Point:
    x: int
    y: float = 0.5


class ApiError(Exception):
    pass


def note(what: str, times: int = 1) -> int:
    for _ in range(times):
        calls.append(what)
    return len(calls)


def total(xs: list[int]) -> int:
    return sum(xs)


def fail(n: int) -> None:
    raise ApiError(f"failed {n}")
