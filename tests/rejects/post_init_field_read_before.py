# error: 11:23: self.slug may be read before it is assigned: assign the fields first in __post_init__
from dataclasses import dataclass, field


@dataclass
class P:
    n: int
    slug: str = field(init=False)

    def __post_init__(self) -> None:
        self.n += len(self.slug)
        self.slug = "a"
