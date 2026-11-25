# error: 11:11: '<' is not supported between instances of P
from dataclasses import dataclass


@dataclass
class P:
    a: int


def main() -> None:
    print(P(1) < P(2))
