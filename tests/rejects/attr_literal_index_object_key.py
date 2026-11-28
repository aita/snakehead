# error: 36:24: expected Literal['walk'], got str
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

from dataclasses import dataclass


@dataclass(frozen=True)
class K:
    n: int


def f(t: T, d: dict[K, int], k: K) -> None:
    if t.mode == "walk":
        n = d[k]
        print(n, label(t.mode))  # use
