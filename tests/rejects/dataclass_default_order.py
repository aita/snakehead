# error: 8:5: non-default argument 'b' follows default argument 'a'
from dataclasses import dataclass


@dataclass
class P:
    a: int = 0
    b: int
