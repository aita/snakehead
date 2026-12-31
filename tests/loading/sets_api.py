"""What tests/loading/plugins/sets.py sets of the program: its variables and constants."""
from typing import Final

LIMIT = 10
SCALE = 0.5
TITLE = "first"
FIXED: Final = 3
count: int = 0
names: list[str] = ["a"]
best: int | None = None


class Mode:
    def __init__(self, name: str) -> None:
        self.name = name


mode = Mode("plain")


def bump() -> None:
    global count
    count += 1


def within(n: int) -> bool:
    return n < LIMIT


def show() -> None:
    print(LIMIT, SCALE, TITLE, FIXED, count, names, best, mode.name, within(7))
