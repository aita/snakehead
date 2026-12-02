# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 18
"""Kept by the range proofs (R1): a call of a function value that pops."""


from typing import Callable


def f(xs: list[int]) -> int:
    def drop() -> int:
        return xs.pop()

    g: Callable[[], int] = drop
    total = 0
    for i in range(len(xs)):
        g()
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3, 4]))


if __name__ == "__main__":
    main()
