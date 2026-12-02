# expect: RecursionError
# expect-cpython: RecursionError
# expect-cpython-line: any
"""Recursion through next() of generators known only by their type: CPython counts it as a
call, though not a generator resumed by a for loop or yield from."""
from collections.abc import Iterator


def count(n: int) -> Iterator[int]:
    yield n


def wrap(it: Iterator[int]) -> Iterator[int]:
    yield next(it, 0) + 1


def main() -> None:
    it = count(0)
    for _ in range(20000):
        it = wrap(it)
    print(next(it))


if __name__ == "__main__":
    main()
