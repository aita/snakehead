# error: 13:22: field n is declared with init=False, it cannot be specified with replace()
from dataclasses import dataclass, field, replace


@dataclass
class P:
    x: int
    n: int = field(default=0, init=False)


def main() -> None:
    p = P(1)
    print(replace(p, n=2))
