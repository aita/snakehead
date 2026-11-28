# error: 38:30: no overload of describe takes (str)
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

from typing import overload


@overload
def describe(m: Literal["walk"]) -> int: ...
@overload
def describe(m: Literal["run"]) -> str: ...
def describe(m: str) -> int | str:
    return 4 if m == "walk" else "fast"


def f(t: T) -> None:
    if t.mode == "walk":
        print(t.name() + str(describe(t.mode)))  # use
