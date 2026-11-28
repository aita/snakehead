# error: 31:33: expected Literal['walk'], got str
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

def code(m: Literal["walk"]) -> int:
    return 1


def f(t: T, xs: list[int]) -> None:
    if t.mode == "walk":
        xs[t.set_run()] += code(t.mode)  # use
