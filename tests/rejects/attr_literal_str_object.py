# error: 37:24: expected Literal['walk'], got str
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

class P:
    def __init__(self, t: T) -> None:
        self.t = t

    def __str__(self) -> str:
        self.t.set_run()
        return "P"


def f(t: T, p: P) -> None:
    if t.mode == "walk":
        s = str(p)
        print(s, label(t.mode))  # use
