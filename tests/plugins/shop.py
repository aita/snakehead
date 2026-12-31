from __future__ import annotations


class Cart:
    def __init__(self) -> None:
        self.items: list[float] = []

    def add(self, x: float, *, n: int = 1) -> Cart:
        for _ in range(n):
            self.items.append(x)
        return self

    def wait(self) -> None:
        pass


def total(c: Cart) -> float:
    return sum(c.items, 0.0)
