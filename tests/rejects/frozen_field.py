# error: 9:5: V is frozen
from dataclasses import dataclass

@dataclass(frozen=True)
class V:
    x: float

def f(v: V) -> None:
    v.x = 1.0
