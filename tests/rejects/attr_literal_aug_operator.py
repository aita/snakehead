# error: 47:26: expected Literal['walk'], got str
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


class Holder:
    def __init__(self, t: T) -> None:
        self.t = t


@dataclass(frozen=True)
class V:
    x: int

    def __add__(self, h: Holder) -> "V":
        h.t.set_run()
        return V(self.x + 1)


def f(t: T, h: Holder) -> None:
    v = V(0)
    if t.mode == "walk":
        # an augmented assignment on a value with a written __add__ (no Operator node)
        v += h
        print(v.x, label(t.mode))  # use
