from enum import Enum

from box import Some


class Kind(Enum):
    A = 0
    B = 1
    C = 2


def f(a: Some[Kind], b: Some[Kind]) -> bool:
    return a == b
