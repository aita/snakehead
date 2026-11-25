# error: 12:11: P() takes 1 positional argument(s) but 2 were given
from dataclasses import dataclass, field


@dataclass
class P:
    a: int
    b: int = field(default=0, kw_only=True)


def main() -> None:
    print(P(1, 2))
