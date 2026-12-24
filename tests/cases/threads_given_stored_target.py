# SPDX-License-Identifier: MIT
"""A class below Thread stores its _target itself."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


class Own(Thread):
    def __init__(self, f: Callable[[], None]) -> None:
        super().__init__()
        self._target = f


t = Own(touch)
t.start()
t.join()
print(SEEN, MINE)
