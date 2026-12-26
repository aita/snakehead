# error: 8:5: __post_init__ (line 10) does not itself assign it on every path
from dataclasses import dataclass, field


@dataclass
class P:
    n: int
    slug: str = field(init=False)

    def __post_init__(self) -> None:
        self.fill()

    def fill(self) -> None:
        self.slug = "a"
