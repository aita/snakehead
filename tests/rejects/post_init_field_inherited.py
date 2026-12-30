# error: 16:5: field more is not in __init__ (init=False) and has no default
from dataclasses import dataclass, field


@dataclass
class P:
    n: int
    slug: str = field(init=False)

    def __post_init__(self) -> None:
        self.slug = "a"


@dataclass
class Q(P):
    more: int = field(init=False)
