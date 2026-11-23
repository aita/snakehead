# error: 6:5: __post_init__ in a frozen dataclass is not supported yet
from dataclasses import dataclass
@dataclass(frozen=True)
class P:
    x: int
    def __post_init__(self) -> None:
        pass
