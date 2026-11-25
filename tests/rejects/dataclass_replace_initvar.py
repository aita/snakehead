# error: 16:11: InitVar k must be specified with replace()
from dataclasses import InitVar, dataclass, replace


@dataclass
class P:
    x: int
    k: InitVar[int]

    def __post_init__(self, k: int) -> None:
        self.x += k


def main() -> None:
    p = P(1, 2)
    print(replace(p, x=2))
