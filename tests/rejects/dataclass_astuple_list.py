# error: 12:11: astuple() of P: its field xs is a list[int], which astuple() would copy deeply
from dataclasses import astuple, dataclass


@dataclass
class P:
    xs: list[int]


def main() -> None:
    p = P([1])
    print(astuple(p))
