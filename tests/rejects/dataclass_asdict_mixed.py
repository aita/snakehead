# error: 13:11: asdict() of P is not supported: its fields are of several types
from dataclasses import asdict, dataclass


@dataclass
class P:
    x: int
    name: str


def main() -> None:
    p = P(1, "a")
    print(asdict(p))
