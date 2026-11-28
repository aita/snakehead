# error: 32:28: expected Literal['walk'], got str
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


def f(t: T, xs: list[int]) -> None:
    if t.mode == "walk":
        total = 0
        for x in xs:
            total += x
        # a loop ends these narrowings, after it too, even one that runs no code
        print(total, label(t.mode))  # use
