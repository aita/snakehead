# SPDX-License-Identifier: MIT
"""A pool of bullets used again and again through a free list: no object is made once it is
full; indexes kept in ints say which are in flight."""
from __future__ import annotations

from typing import Final

from rng import Rng

CAPACITY: Final = 2048


class Bullet:
    def __init__(self, index: int) -> None:
        self.index = index
        self.x = 0.0
        self.y = 0.0
        self.vx = 0.0
        self.vy = 0.0
        self.life = 0
        self.live = False


class Pool:
    def __init__(self) -> None:
        self.bullets: list[Bullet] = [Bullet(i) for i in range(CAPACITY)]
        self.free: list[int] = [i for i in range(CAPACITY)]
        self.fired = 0
        self.missed = 0

    def fire(self, x: float, y: float, vx: float, vy: float, life: int) -> None:
        if not self.free:
            self.missed += 1
            return
        b = self.bullets[self.free.pop()]
        b.x = x
        b.y = y
        b.vx = vx
        b.vy = vy
        b.life = life
        b.live = True
        self.fired += 1

    def update(self) -> int:
        live = 0
        for b in self.bullets:
            if not b.live:
                continue
            b.x += b.vx
            b.y += b.vy
            b.life -= 1
            if b.life <= 0 or b.x < 0.0 or b.x > 640.0:
                b.live = False
                self.free.append(b.index)
            else:
                live += 1
        return live


class World:
    def __init__(self) -> None:
        self.rng = Rng(31337)
        self.pool = Pool()
        self.live = 0


def setup() -> World:
    return World()


def frame(w: World) -> None:
    rng = w.rng
    for _ in range(64):
        w.pool.fire(320.0, 240.0, float(rng.below(9) - 4), float(rng.below(9) - 4), 20 + rng.below(30))
    w.live += w.pool.update()


def report(w: World) -> int:
    return w.live + w.pool.fired * 3 + w.pool.missed * 5 + len(w.pool.free) + w.rng.state
