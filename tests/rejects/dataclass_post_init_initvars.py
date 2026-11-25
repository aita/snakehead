# error: 10:5: __post_init__ must take the InitVars: `def __post_init__(self, k: int) -> None`
from dataclasses import InitVar, dataclass


@dataclass
class P:
    x: int
    k: InitVar[int]

    def __post_init__(self) -> None:
        pass
