# error: 19:24: expected Literal['walk'], got str
from typing import Literal


def both(n: int, m: Literal["walk"]) -> None:
    print(n, m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"

    def tick(self) -> int:
        return 1


def f(t: T) -> None:
    if t.mode == "walk":
        both(t.tick(), t.mode)
