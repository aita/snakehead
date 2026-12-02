# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through a with block's __enter__."""
from types import TracebackType


class Guard:
    def __init__(self, n: int) -> None:
        self.n = n

    def __enter__(self) -> int:
        return down(self.n - 1)

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        pass


def down(n: int) -> int:
    if n <= 0:
        return 0
    with Guard(n) as v:
        return v + 1


def main() -> None:
    print(down(10000000))


if __name__ == "__main__":
    main()
