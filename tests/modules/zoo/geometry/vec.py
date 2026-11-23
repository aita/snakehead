"""A value dataclass and functions on it, used from other modules."""
from dataclasses import dataclass
from typing import Final

DIMENSIONS: Final = 2
_EPSILON: Final = 1e-9


@dataclass(frozen=True)
class Vec:
    x: float
    y: float

    def __add__(self, o: "Vec") -> "Vec":
        return Vec(self.x + o.x, self.y + o.y)

    def scaled(self, k: float) -> "Vec":
        return Vec(self.x * k, self.y * k)


def dot(a: Vec, b: Vec) -> float:
    return a.x * b.x + a.y * b.y


def is_zero(v: Vec) -> bool:
    return abs(v.x) < _EPSILON and abs(v.y) < _EPSILON
