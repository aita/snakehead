# SPDX-License-Identifier: MIT
"""Entities with int and float fields, and a method each a frame: they pick a target, move
towards it, strike it when it is near, and come back when they fall."""
from __future__ import annotations

from typing import Final

from rng import Rng

SPEED: Final = 1.5
REACH: Final = 40.0


class Fighter:
    def __init__(self, ident: int, team: int, x: float, y: float) -> None:
        self.ident = ident
        self.team = team
        self.x = x
        self.y = y
        self.vx = 0.0
        self.vy = 0.0
        self.hp = 100
        self.cooldown = 0
        self.score = 0
        self.target: Fighter | None = None

    def think(self, world: World) -> None:
        if self.target is None or world.rng.below(16) == 0:
            other = world.fighters[world.rng.below(len(world.fighters))]
            if other.team != self.team:
                self.target = other

    def move(self) -> None:
        target = self.target
        if target is None:
            return
        dx = target.x - self.x
        dy = target.y - self.y
        d = abs(dx) + abs(dy) + 0.001
        self.vx = self.vx * 0.9 + dx / d * SPEED
        self.vy = self.vy * 0.9 + dy / d * SPEED
        self.x += self.vx
        self.y += self.vy

    def strike(self, world: World) -> None:
        if self.cooldown > 0:
            self.cooldown -= 1
            return
        target = self.target
        if target is None:
            return
        if abs(target.x - self.x) + abs(target.y - self.y) < REACH:
            target.hurt(3 + world.rng.below(8), self)
            self.cooldown = 5 + world.rng.below(10)

    def hurt(self, damage: int, by: Fighter) -> None:
        self.hp -= damage
        if self.hp <= 0:
            by.score += 10
            self.hp = 100
            self.target = None


class World:
    def __init__(self, count: int) -> None:
        self.rng = Rng(2024)
        self.tick = 0
        self.fighters: list[Fighter] = []
        for i in range(count):
            self.fighters.append(Fighter(i, i % 2, self.rng.unit() * 800.0, self.rng.unit() * 600.0))

    def update(self) -> None:
        self.tick += 1
        for f in self.fighters:
            f.think(self)
            f.move()
            f.strike(self)


def setup() -> World:
    return World(2000)


def frame(w: World) -> None:
    w.update()


def report(w: World) -> int:
    total = w.tick + w.rng.state
    for f in w.fighters:
        total += f.score * 7 + f.hp + int(f.x)
    return total
