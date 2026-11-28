# error: 26:18: expected Literal['walk'], got str
from typing import Literal


def walk(m: Literal["walk"]) -> None:
    print(m)


class P:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, P) and self.n == other.n


class T:
    def __init__(self) -> None:
        self.mode: Literal["walk", "run"] = "walk"


def f(t: T, a: P, b: P) -> None:
    if t.mode == "walk":
        # == on objects runs __eq__, which could change the field
        if a == b:
            walk(t.mode)
