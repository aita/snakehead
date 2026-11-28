# error: 36:17: expected Literal['walk'], got str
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

class Box:
    def __init__(self) -> None:
        self.v = 0


def pick(a: Box, m: Literal["walk"]) -> Box:
    return a


def f(t: T, a: Box) -> None:
    if t.mode == "walk":
        pick(a, t.mode).v = t.set_run() + 9  # use
