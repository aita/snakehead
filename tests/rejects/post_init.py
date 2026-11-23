# error: 9:5: __post_init__ must be `def __post_init__(self) -> None`
from dataclasses import dataclass


@dataclass
class P:
    x: int

    def __post_init__(self, y: int) -> None:
        pass
