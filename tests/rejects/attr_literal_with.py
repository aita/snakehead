# error: 44:25: expected Literal['walk'], got str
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

from types import TracebackType


class Ctx:
    def __init__(self, t: T) -> None:
        self.t = t

    def __enter__(self) -> int:
        return self.t.set_run()

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


def f(t: T) -> None:
    c = Ctx(t)
    if t.mode == "walk":
        with c:
            print(label(t.mode))  # use
