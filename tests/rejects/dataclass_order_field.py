# error: 11:11: order comparison of P: its field xs is a list[int], which is not supported yet
from dataclasses import dataclass


@dataclass(order=True)
class P:
    xs: list[int]


def main() -> None:
    print(P([1]) < P([2]))
