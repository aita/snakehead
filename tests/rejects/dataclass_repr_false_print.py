# error: 11:11: printing a P is not supported yet
from dataclasses import dataclass


@dataclass(repr=False)
class P:
    x: int


def main() -> None:
    print(P(1))
