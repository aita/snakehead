# SPDX-License-Identifier: MIT
"""Typed functions that change a list of Anys, which other typed code may hold a copy of."""

from typing import Any


class Keeps:
    def __init__(self, items: list[int]) -> None:
        self.items = items


class Box:
    def __init__(self, xs: list[Any]) -> None:
        self.xs = xs

    def grow(self) -> None:
        self.xs += [1]


def change(k: int, xs: list[Any]) -> str:
    if k == 0:
        xs.append(1)
    elif k == 1:
        xs[0] = 5
    elif k == 2:
        for i in range(len(xs)):
            xs[i] = 7
    elif k == 3:
        xs.pop()
    elif k == 4:
        xs += [1]
    elif k == 5:
        xs *= 2
    elif k == 6:
        xs.clear()
    elif k == 7:
        xs.insert(0, 1)
    elif k == 8:
        del xs[0]
    elif k == 9:
        xs[0:1] = []
    elif k == 10:
        del xs[0:1]
    elif k == 11:
        xs.reverse()
    elif k == 12:
        xs.extend([4])
    elif k == 13:
        Box(xs).grow()
    else:
        xs[-1] = 3
    return "changed"
