# SPDX-License-Identifier: MIT
"""Object churn: each frame makes particles and the events they give, keeps some and drops the
rest, so that the collector has work at each of the host's steps."""
from __future__ import annotations

from rng import Rng


class Vec:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y


class Particle:
    def __init__(self, pos: Vec, vel: Vec, life: int) -> None:
        self.pos = pos
        self.vel = vel
        self.life = life

    def update(self) -> bool:
        self.pos = Vec(self.pos.x + self.vel.x, self.pos.y + self.vel.y)
        self.life -= 1
        return self.life > 0


class Event:
    def __init__(self, kind: int, at: Vec) -> None:
        self.kind = kind
        self.at = at


class World:
    def __init__(self) -> None:
        self.rng = Rng(99)
        self.particles: list[Particle] = []
        self.counts: list[int] = [0] * 8
        self.far = 0.0

    def emit(self, count: int) -> None:
        rng = self.rng
        for _ in range(count):
            pos = Vec(rng.unit() * 100.0, rng.unit() * 100.0)
            vel = Vec(rng.unit() - 0.5, rng.unit() - 0.5)
            self.particles.append(Particle(pos, vel, 10 + rng.below(30)))

    def update(self) -> None:
        self.emit(100)
        kept: list[Particle] = []
        events: list[Event] = []
        for p in self.particles:
            if p.update():
                kept.append(p)
            else:
                events.append(Event(self.rng.below(8), p.pos))
        self.particles = kept
        for e in events:
            self.counts[e.kind] += 1
            self.far = max(self.far, e.at.x)


def setup() -> World:
    return World()


def frame(w: World) -> None:
    w.update()


def report(w: World) -> int:
    total = len(w.particles) + w.rng.state + int(w.far)
    for i, n in enumerate(w.counts):
        total += n * (i + 1)
    return total
