# SPDX-License-Identifier: MIT
"""The function a thread runs comes from a module variable's dict."""

from collections.abc import Callable
from threading import Thread

SEEN: list[str] = []
MINE: list[str] = ["main"]


def touch() -> None:
    SEEN.append("touched")


def other() -> None:
    SEEN.append("other")


CALLBACKS: dict[str, Callable[[], None]] = {"a": touch, "b": other}
t = Thread(target=CALLBACKS["a"])
t.start()
t.join()
print(SEEN, MINE)
