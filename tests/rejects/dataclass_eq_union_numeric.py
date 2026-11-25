# error: 11:11: == on P is not supported yet: a field's type cannot be compared as CPython does
from dataclasses import dataclass


@dataclass
class P:
    v: int | float


def main() -> None:
    print(P(1) == P(1.0))
