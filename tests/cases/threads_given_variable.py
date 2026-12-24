# SPDX-License-Identifier: MIT
"""The function a thread runs comes from a module variable, which was assigned again."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


CALLBACK: Callable[[], None] = other
CALLBACK = touch
t = Thread(target=CALLBACK)
t.start()
t.join()
print(SEEN, MINE)
