# error: 19:14: expected Literal['walk'], got str
from collections.abc import Iterator
from typing import Literal


def walk(m: Literal["walk"]) -> None:
    print(m)


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"


def g(t: T) -> Iterator[int]:
    if t.mode == "walk":
        # the caller runs between the yield and the read
        yield 1
        walk(t.mode)
