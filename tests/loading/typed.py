"""What callbacks.py gives plugins/calls.py: typed code that takes and keeps functions."""
from __future__ import annotations

from collections.abc import Callable


class Point:
    def __init__(self, x: int, name: str) -> None:
        self.x = x
        self.name = name


def quote(text: str) -> str:
    return f"'{text}'"


def nothing(by: int) -> int:
    return -1


class Events:
    def __init__(self) -> None:
        self.handlers: dict[str, Callable[[str], str]] = {}
        self.counted: Callable[[int], int] = nothing
        self.points: Callable[[Point, int], Point] | None = None

    def on(self, name: str, f: Callable[[str], str]) -> None:
        self.handlers[name] = f

    def later(self, f: Callable[[], int]) -> None:
        print("later", f())

    def maybe(self, f: Callable[[float], float] | None) -> None:
        print("maybe", "none" if f is None else str(f(0.5)))

    def move(self, p: Point, n: int) -> Point:
        f = self.points
        return p if f is None else f(p, n)

    def run(self, name: str, text: str) -> str:
        return self.handlers[name](text)
