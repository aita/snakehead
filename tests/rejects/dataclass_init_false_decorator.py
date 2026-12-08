# error: 6:1: @dataclass(init=False) without its own __init__ is not supported yet
from dataclasses import dataclass


@dataclass(init=False)
class P:
    x: int = 0
