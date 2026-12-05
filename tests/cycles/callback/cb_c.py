"""Outside the cycle: runs the functions put in hooks."""
from typing import Callable

hooks: list[Callable[[], None]] = []


def fire() -> None:
    for h in hooks:
        h()
