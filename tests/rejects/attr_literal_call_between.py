# error: 22:14: expected Literal['walk'], got str
from typing import Literal


def walk(m: Literal["walk"]) -> None:
    print(m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"


def log(t: T) -> None:
    print("walking")


def f(t: T) -> None:
    if t.mode == "walk":
        # a call between the test and the use may change the field: the narrowing ends
        log(t)
        walk(t.mode)
