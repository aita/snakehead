# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a with block's __exit__."""
from types import TracebackType


class Guard:
    def __init__(self, n: int) -> None:
        self.n = n

    def __enter__(self) -> int:
        return self.n

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        down(self.n - 1)


def down(n: int) -> int:
    if n <= 0:
        return 0
    with Guard(n) as v:
        return v + 1


def main() -> None:
    print(down(10000000))


if __name__ == "__main__":
    main()
