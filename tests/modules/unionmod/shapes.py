from dataclasses import dataclass


@dataclass
class Dot:
    x: int


@dataclass
class Word:
    y: str


def show(v: Dot | Word) -> str:
    return f"{v} {v!r}"
