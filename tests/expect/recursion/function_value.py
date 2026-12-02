# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a function passed as a value and called by another."""
from collections.abc import Callable


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n)


def down(n: int) -> int:
    if n <= 0:
        return 0
    return apply(down, n - 1) + 1


def main() -> None:
    print(down(10000000))


if __name__ == "__main__":
    main()
