# SPDX-License-Identifier: MIT
"""An object given as a `T | Any`, a value that may be None: the same object, so what is returned,
stored or passed on is not in a frame."""

from typing import Any


class Node:
    def __init__(self, name: str) -> None:
        self.name = name


kept: list[Node] = []


def given(x: int) -> Node | Any:
    return None if x < 0 else Node("a")


def through(x: int) -> Node | Any:
    n = Node("b")
    m: Node | Any = n
    return m


def stored(x: int) -> None:
    n: Node | Any = Node("c")
    kept.append(n)


def read(x: int) -> int:
    n: Node | Any = Node("d")
    return len(n.name) + x


stored(1)
print(given(1).name, through(1).name, read(1), len(kept))
