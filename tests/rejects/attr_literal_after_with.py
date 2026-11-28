# error: 45:21: expected Literal['walk'], got str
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
        return 0

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        self.t.set_run()


def f(t: T) -> None:
    c = Ctx(t)
    if t.mode == "walk":
        with c:
            pass
        print(label(t.mode))  # use
