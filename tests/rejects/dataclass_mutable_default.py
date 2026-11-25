# error: 7:21: mutable default list for field xs is not allowed: use default_factory
from dataclasses import dataclass


@dataclass
class P:
    xs: list[int] = []
