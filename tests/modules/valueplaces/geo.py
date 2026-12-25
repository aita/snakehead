from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    x: int


origin = P(1)


def move(x: int) -> None:
    global origin
    origin = P(x)
