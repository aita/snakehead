# error: 35:25: expected Literal['walk'], got str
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

class Stop(Exception):
    pass


def f(t: T) -> None:
    if t.mode == "walk":
        try:
            t.set_run()
            raise Stop()
        except Stop:
            print(label(t.mode))  # use
