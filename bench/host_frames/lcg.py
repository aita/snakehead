# SPDX-License-Identifier: MIT
"""A frame of draws alone: each picks a list's element, stores it in a field and adds to a float."""
from __future__ import annotations

from rng import Rng


class Item:
    def __init__(self, weight: float) -> None:
        self.weight = weight


class World:
    def __init__(self) -> None:
        self.rng = Rng(12345)
        self.items: list[Item] = [Item(i * 0.25) for i in range(64)]
        self.last = self.items[0]
        self.total = 0.0
        self.frames = 0


def setup() -> World:
    return World()


def frame(w: World) -> None:
    rng = w.rng
    items = w.items
    for _ in range(20000):
        w.last = items[rng.below(len(items))]
        w.total += w.last.weight
    w.frames += 1


def report(w: World) -> int:
    return int(w.total) + w.rng.state + w.frames
