"""Typed code that changes, keeps or only reads the dict it is given."""

from typing import Any


def fill(d: dict[str, Any]) -> None:
    d["n"] = 1


def through(d: dict[str, Any]) -> None:
    fill(d)


def maybe(d: dict[str, Any] | None) -> None:
    if d is not None:
        d.clear()


def total(d: dict[str, Any]) -> int:
    n = 0
    for k in d:
        n += len(k)
    return n


class Box:
    def __init__(self, d: dict[str, Any]) -> None:
        self.d = d

    def put(self) -> None:
        self.d["m"] = 2
