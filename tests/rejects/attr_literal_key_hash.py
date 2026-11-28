# error: 42:21: expected Literal['walk'], got str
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

class K:
    def __init__(self, t: T) -> None:
        self.t = t

    def __hash__(self) -> int:
        return self.t.set_run()

    def __eq__(self, other: object) -> bool:
        return isinstance(other, K)


def code(m: Literal["walk"]) -> int:
    return 1


def f(t: T, d: dict[K, int], k: K) -> None:
    if t.mode == "walk":
        d[k] = code(t.mode)  # use
