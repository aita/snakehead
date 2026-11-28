# error: 37:21: expected Literal['walk'], got str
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

from collections.abc import Iterator


def gen(t: T) -> Iterator[int]:
    t.set_run()
    yield 1


def f(t: T) -> None:
    g = gen(t)
    if t.mode == "walk":
        next(g)
        print(label(t.mode))  # use
