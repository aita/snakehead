# error: 11:13: dict keys must be
from dataclasses import dataclass


@dataclass
class P:
    x: int


def main() -> None:
    d: dict[P, int] = {}
    print(len(d))
