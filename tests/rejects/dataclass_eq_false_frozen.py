# error: 11:11: compares identity, which a frozen dataclass (a value) does not have
from dataclasses import dataclass


@dataclass(frozen=True, eq=False)
class P:
    x: int


def main() -> None:
    print(P(1) == P(1))
