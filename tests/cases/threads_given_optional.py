# SPDX-License-Identifier: MIT
"""The function a thread runs comes from a module variable narrowed by a test."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


CALLBACK: Callable[[], None] | None = None


def make() -> Thread:
    global CALLBACK
    CALLBACK = touch
    if CALLBACK is not None:
        return Thread(target=CALLBACK)
    return Thread(target=other)


t = make()
t.start()
t.join()
print(SEEN, MINE)
