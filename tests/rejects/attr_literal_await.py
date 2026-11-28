# error: 33:21: expected Literal['walk'], got str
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


async def other(t: T) -> int:
    return t.set_run()


async def f(t: T) -> None:
    if t.mode == "walk":
        await other(t)
        print(label(t.mode))  # use
