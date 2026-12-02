# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a bound method passed as a value."""
from collections.abc import Callable


class Counter:
    def __init__(self) -> None:
        self.hits = 0

    def down(self, n: int) -> int:
        self.hits += 1
        if n <= 0:
            return 0
        return twice(self.down, n - 1)


def twice(f: Callable[[int], int], n: int) -> int:
    return f(n) + 1


def main() -> None:
    print(Counter().down(10000000))


if __name__ == "__main__":
    main()
