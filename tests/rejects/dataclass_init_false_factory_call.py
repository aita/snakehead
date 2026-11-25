# error: 11:43: a field outside __init__ (init=False) made by a default_factory other than a literal
from dataclasses import dataclass, field


def start() -> list[int]:
    return [1]


@dataclass
class P:
    xs: list[int] = field(default_factory=start, init=False)
