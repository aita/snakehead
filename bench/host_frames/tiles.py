# SPDX-License-Identifier: MIT
"""A tile map in lists, row by row: each frame ages every tile from its neighbours, digs a few
tiles at random and moves walkers over the map."""
from __future__ import annotations

from typing import Final

from rng import Rng

WIDTH: Final = 96
HEIGHT: Final = 64
EMPTY: Final = 0
DIRT: Final = 1
STONE: Final = 2


class Walker:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y
        self.carried = 0

    def step(self, m: TileMap, rng: Rng) -> None:
        d = rng.below(4)
        nx = self.x
        ny = self.y
        if d == 0:
            nx += 1
        elif d == 1:
            nx -= 1
        elif d == 2:
            ny += 1
        else:
            ny -= 1
        if m.at(nx, ny) == EMPTY:
            self.x = nx
            self.y = ny
        elif m.inside(nx, ny):
            m.tiles[ny][nx] = EMPTY
            self.carried += 1


class TileMap:
    def __init__(self, rng: Rng) -> None:
        self.tiles: list[list[int]] = [[rng.below(3) for _ in range(WIDTH)] for _ in range(HEIGHT)]
        self.light: list[int] = [0] * (WIDTH * HEIGHT)

    def inside(self, x: int, y: int) -> bool:
        return 0 <= x < WIDTH and 0 <= y < HEIGHT

    def at(self, x: int, y: int) -> int:
        if not self.inside(x, y):
            return STONE
        return self.tiles[y][x]

    def relight(self) -> int:
        """Each tile's light: the empty tiles beside it, and half of what it had."""
        lit = 0
        for y in range(HEIGHT):
            row = self.tiles[y]
            for x in range(WIDTH):
                n = 0
                if x > 0 and row[x - 1] == EMPTY:
                    n += 1
                if x < WIDTH - 1 and row[x + 1] == EMPTY:
                    n += 1
                if self.at(x, y - 1) == EMPTY:
                    n += 1
                if self.at(x, y + 1) == EMPTY:
                    n += 1
                i = y * WIDTH + x
                v = self.light[i] // 2 + n * 8
                self.light[i] = v
                if v > 24:
                    lit += 1
        return lit


class World:
    def __init__(self) -> None:
        self.rng = Rng(7)
        self.map = TileMap(self.rng)
        self.walkers: list[Walker] = [Walker(self.rng.below(WIDTH), self.rng.below(HEIGHT)) for _ in range(200)]
        self.lit = 0


def setup() -> World:
    return World()


def frame(w: World) -> None:
    w.lit += w.map.relight()
    for walker in w.walkers:
        walker.step(w.map, w.rng)
    for _ in range(40):
        w.map.tiles[w.rng.below(HEIGHT)][w.rng.below(WIDTH)] = 1 + w.rng.below(2)


def report(w: World) -> int:
    total = w.lit + w.rng.state
    for walker in w.walkers:
        total += walker.carried * 31 + walker.x + walker.y
    return total
