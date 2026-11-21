# error: 9:5: __post_init__ in a dataclass is not supported yet
from dataclasses import dataclass


@dataclass
class P:
    x: int

    def __post_init__(self) -> None:
        print("made")
