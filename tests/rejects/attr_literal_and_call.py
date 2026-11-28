# error: 20:14: expected Literal['walk'], got str
from typing import Literal


def walk(m: Literal["walk"]) -> None:
    print(m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"

    def ready(self) -> bool:
        return True


def f(t: T) -> None:
    # ready() runs after the test
    if t.mode == "walk" and t.ready():
        walk(t.mode)
