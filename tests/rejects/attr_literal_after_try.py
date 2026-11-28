# error: 43:21: expected Literal['walk'], got str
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


def f(t: T, go: bool) -> None:
    if t.mode == "walk":
        try:
            if go:
                t.set_run()
                raise Boom()
            print("stayed")
        except Boom:
            pass
        print(label(t.mode))  # use
