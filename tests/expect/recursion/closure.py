# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a lambda kept in a field and called from there."""
from collections.abc import Callable


class Box:
    def __init__(self) -> None:
        self.f: Callable[[int], int] = lambda n: 0


def down(box: Box, n: int) -> int:
    if n <= 0:
        return 0
    return box.f(n - 1) + 1


def main() -> None:
    box = Box()
    box.f = lambda n: down(box, n)
    print(down(box, 10000000))


if __name__ == "__main__":
    main()
