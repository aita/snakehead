# error: 9:28: TypeIs[P] is not supported: a Protocol's members are looked for when compiling, not while the program runs
from typing import Protocol, TypeIs


class P(Protocol):
    n: int


def f(x: object) -> TypeIs[P]:
    return True
