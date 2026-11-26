# error: 11:12: == on Bag is not supported yet: a field's type cannot be compared as CPython does
from dataclasses import dataclass


@dataclass
class Bag:
    items: int | float


def f(a: Bag, b: Bag) -> bool:
    return a == b
