# error: 12:23: `in` on a list[Order] is not supported: it would compare dataclasses by their fields
from dataclasses import dataclass


@dataclass
class Order:
    target: int


def main() -> None:
    orders = [Order(1)]
    print(Order(1) in orders)
