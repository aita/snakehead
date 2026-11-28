# error: 18:24: expected Literal['walk'], got str
from typing import Literal


def walk(m: Literal["walk"]) -> int:
    return len(m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"


def f(t: T) -> None:
    if t.mode == "walk":
        for _ in range(2):
            # the call in one pass runs before the next pass's read
            print(walk(t.mode))
