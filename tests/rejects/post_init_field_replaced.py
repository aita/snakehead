# error: 16:5: this __post_init__ replaces the one that assigns self.slug
from dataclasses import dataclass, field


@dataclass
class P:
    n: int
    slug: str = field(init=False)

    def __post_init__(self) -> None:
        self.slug = "a"


@dataclass
class Q(P):
    def __post_init__(self) -> None:
        self.n += 1
