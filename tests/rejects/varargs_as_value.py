# error: 14:17: total has *args or keyword-only parameters: as a value it is not supported yet (call it, or wrap it in a lambda)
from collections.abc import Callable


def total(*xs: int) -> int:
    return sum(xs)


def apply(f: Callable[[int], int]) -> int:
    return f(1)


def main() -> None:
    print(apply(total))
