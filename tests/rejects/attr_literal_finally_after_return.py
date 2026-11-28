# error: 42:25: expected Literal['walk'], got str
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

class Boom(Exception):
    pass


def boom(t: T) -> None:
    t.set_run()
    raise Boom()


def f(t: T, go: bool) -> int:
    if t.mode == "walk":
        try:
            if go:
                t.set_run()
                return 0
            print("stayed")
        finally:
            print(label(t.mode))  # use
    return 1
