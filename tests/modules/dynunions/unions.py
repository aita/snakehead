# SPDX-License-Identifier: MIT
# Functions and a class whose parameters are unions, for dynunions.py
from __future__ import annotations

from typing import Protocol


class Named(Protocol):
    n: int

    def name(self, k: int) -> str: ...


class K:
    def __init__(self) -> None:
        self.n = 3

    def name(self, k: int) -> str:
        return "K" * (k + self.n)


class B:
    pass


def number(x: int | str | None) -> str:
    if isinstance(x, str):
        return "str " + x
    return "None" if x is None else f"int {x + 1}"


def half(x: float | str) -> str:
    return x if isinstance(x, str) else str(x / 2)


def named(x: str | Named | B) -> str:
    if isinstance(x, str):
        return x
    if isinstance(x, B):
        return "B"
    return x.name(1)


def maybe(x: Named | None) -> str:
    return "None" if x is None else x.name(0)


class Made:
    def __init__(self, x: str | Named | B, *, y: Named | int = 1) -> None:
        self.t = named(x) + (str(y) if isinstance(y, int) else y.name(1))
