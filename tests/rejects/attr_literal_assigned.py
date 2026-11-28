# error: 17:14: expected Literal['walk'], got str
from typing import Literal


def walk(m: Literal["walk"]) -> None:
    print(m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"


def f(t: T, u: T) -> None:
    if t.mode == "walk":
        u.mode = "run"   # u may be t
        walk(t.mode)
