# SPDX-License-Identifier: MIT
"""A thread is given a list of functions as an argument, and calls each in a for."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


def every(fs: list[Callable[[], None]]) -> None:
    for f in fs:
        f()


FS = [touch, other]
t = Thread(target=every, args=(FS,))
t.start()
t.join()
print(SEEN, MINE)
