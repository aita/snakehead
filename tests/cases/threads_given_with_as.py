# SPDX-License-Identifier: MIT
"""A thread's with gives it a function."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


class Gives:
    def __init__(self, f: Callable[[], None]) -> None:
        self.f = f

    def __enter__(self) -> Callable[[], None]:
        return self.f

    def __exit__(self, kind: object, value: object, trace: object) -> None:
        pass


def enters(g: Gives) -> None:
    with g as f:
        f()


GIVES = Gives(touch)
t = Thread(target=enters, args=(GIVES,))
t.start()
t.join()
print(SEEN, MINE)
