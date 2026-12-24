"""A program with hints, run before the prompt: typed code, a module of its own."""

import math
from dataclasses import dataclass

Vec = tuple[float, float]
LIMIT: int = 10


@dataclass
class P:
    x: int
    y: int = 2


def norm(v: Vec) -> float:
    return math.hypot(v[0], v[1])


def add(a: P, b: P) -> P:
    return P(a.x + b.x, a.y + b.y + LIMIT)


items: list[P] = [P(1), P(2)]


def main() -> None:
    print("typed main", add(items[0], items[1]), __name__)


if __name__ == "__main__":
    main()
