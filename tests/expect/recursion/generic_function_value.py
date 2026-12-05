# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a function value called by a generic higher-order function: the call of
the value inside `apply` is a node of the function's type, whichever T is."""
from collections.abc import Callable


def apply[T](f: Callable[[T], T], x: T) -> T:
    return f(x)


def down(n: int) -> int:
    if n <= 0:
        return 0
    return apply(down, n - 1) + 1


def main() -> None:
    print(down(10000000))


if __name__ == "__main__":
    main()
