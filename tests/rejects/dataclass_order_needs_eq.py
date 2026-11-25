# error: 6:1: @dataclass(order=True) needs eq=True
from dataclasses import dataclass


@dataclass(order=True, eq=False)
class P:
    a: int
