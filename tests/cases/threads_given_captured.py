# SPDX-License-Identifier: MIT
"""A thread's match takes a function out of an object."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


class Holds:
    def __init__(self, f: Callable[[], None]) -> None:
        self.f = f


def matches(h: Holds | None) -> None:
    match h:
        case Holds(f=g):
            g()
        case None:
            pass


HOLDS = Holds(touch)
t = Thread(target=matches, args=(HOLDS,))
t.start()
t.join()
print(SEEN, MINE)
