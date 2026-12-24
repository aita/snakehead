# SPDX-License-Identifier: MIT
"""A thread takes a function out of a tuple it is given."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


def second(pair: tuple[int, Callable[[], None]]) -> None:
    n, f = pair
    if n > 0:
        f()


PAIR = (1, touch)
t = Thread(target=second, args=(PAIR,))
t.start()
t.join()
print(SEEN, MINE)
