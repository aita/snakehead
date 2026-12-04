"""A call cycle that passes through a host function is not reported: update -> emit ->
on_bounce -> update is a real cycle (the host's emit calls node.on_bounce()), but it gets no
cpython-may-diff warning, an accepted false negative (SPEC.md 8.1 item 3); a cycle of script
calls still gets one, a method's included."""

from host import Node, emit


class Mover(Node):
    def __init__(self) -> None:
        super().__init__()
        self.x = 0.0
        self.hits = 0

    def update(self, dt: float) -> None:
        self.x += dt
        if self.x > 1.0:
            emit(self)

    def on_bounce(self) -> None:
        self.hits += 1
        if self.hits < 2:
            self.update(0.5)

    def depth(self, n: int) -> int:
        return 0 if n == 0 else 1 + self.depth(n - 1)


def run(m: Mover, steps: int) -> None:
    for _ in range(steps):
        m.update(0.25)


def main() -> None:
    m = Mover()
    run(m, 8)
    print(m.hits, m.depth(3))


if __name__ == "__main__":
    main()
