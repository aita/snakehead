"""Module variables that functions rebind with `global` (tests/modules/globals)."""
from collections.abc import Iterator

SCORE = 0
HISTORY: list[int] = []
NAME = "none"
TICKS = 0


def add(n: int) -> None:
    global SCORE
    SCORE += n
    HISTORY.append(SCORE)


def rename(s: str) -> None:
    global NAME
    NAME = s


def ticker(n: int) -> Iterator[int]:
    global TICKS
    for _ in range(n):
        TICKS += 1
        yield TICKS


def counter() -> int:
    def bump() -> None:
        global TICKS
        TICKS += 10

    bump()
    return TICKS


class Board:
    def reset(self) -> None:
        global SCORE, HISTORY
        SCORE = 0
        HISTORY = [0]
