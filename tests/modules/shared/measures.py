"""A module of tests/modules/shelf found through its snakehead.build's paths= (PYTHONPATH under
CPython)."""
from dataclasses import dataclass
from typing import Final

UNIT: Final = 1.5


def area(w: float, h: float) -> float:
    return w * h * UNIT


@dataclass(frozen=True)
class Box:
    side: float

    def volume(self) -> float:
        return self.side * self.side * self.side
