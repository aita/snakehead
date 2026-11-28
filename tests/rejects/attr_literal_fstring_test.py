# error: 37:25: expected Literal['walk'], got str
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
        if f"{p}" == "P":
            print(label(t.mode))  # use
