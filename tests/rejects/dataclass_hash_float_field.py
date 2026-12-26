# error: 7:5: its field x is a float: not supported yet
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    x: float


def main() -> None:
    s = {P(1.0)}
    print(len(s))
