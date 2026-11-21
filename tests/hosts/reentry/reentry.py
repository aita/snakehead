"""A script against a host API (host.pyi).

`Mover` derives from the host's `Node`, whose `update` and `on_bounce` it
overrides; the host calls them. `emit` is a host call that re-enters script
code: `on_bounce` faults (an index out of range) on a node's third bounce, the
host reports it and abandons that node's `update`.
"""
from host import Node, emit


class Mover(Node):
    def __init__(self, i: int) -> None:
        super().__init__()
        self.x = float(i % 100)
        self.y = float(i // 100 % 100)
        self.vx = float(i % 13) * 6.0 - 36.0
        self.vy = float(i % 11) * 3.0 - 15.0
        self.hits = 0
        self.slots = [0, 0, 0]

    def update(self, dt: float) -> None:
        self.x += self.vx * dt
        self.y += self.vy * dt
        if self.x < 0.0 or self.x > 100.0:
            self.vx = -self.vx
            emit(self)
        if self.y < 0.0 or self.y > 100.0:
            self.vy = -self.vy

    def on_bounce(self) -> None:
        self.hits += 1
        self.slots[self.hits] += 1
