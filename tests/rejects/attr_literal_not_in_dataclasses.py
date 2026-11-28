# error: 39:25: expected Literal['walk'], got str
from typing import Literal


def label(m: Literal["walk"]) -> str:
    return m


class T:
    def __init__(self) -> None:
        self.mode: Literal["run", "walk"] = "walk"

    def set_run(self) -> int:
        self.mode = "run"
        return 0

    def name(self) -> str:
        self.mode = "run"
        return "N"

    def flip(self) -> Literal["a", "b"]:
        self.mode = "run"
        return "a"

from dataclasses import dataclass


@dataclass
class P:
    n: int

    def __eq__(self, other: object) -> bool:
        return isinstance(other, P) and self.n == other.n


def f(t: T, k: P, ks: list[P]) -> None:
    if t.mode == "walk":
        if k not in ks:
            print(label(t.mode))  # use
