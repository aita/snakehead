# snakehead: mode=python
# A store into an object that takes none, in a function that ran often (a JIT keeps the class's field there).
from dataclasses import FrozenInstanceError, dataclass
from typing import Any, NamedTuple


class Open:
    def __init__(self, x):
        self.x: Any = x


@dataclass(frozen=True)
class Closed:
    x: Any


class Pair(NamedTuple):
    x: Any
    y: Any


def store(o, v):
    o.x = v
    return o.x


def read(o):
    return o.x


def many(o):
    n = 0
    for i in range(400):
        try:
            store(o, i)
            n += 1
        except (FrozenInstanceError, AttributeError):
            pass
    return n


for make in (Open(-1), Closed(-1), Pair(-1, -2), Open(-1)):
    print(type(make).__name__, many(make), sum(read(make) for _ in range(300)))
