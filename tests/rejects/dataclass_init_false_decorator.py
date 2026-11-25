# error: 5:12: @dataclass(init=False) is not supported yet
from dataclasses import dataclass


@dataclass(init=False)
class P:
    x: int = 0
