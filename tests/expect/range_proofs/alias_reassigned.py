# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 13
"""Kept by the range proofs (R1): the alias assigned a second time."""


def f(xs: list[int]) -> int:
    n = len(xs)
    if len(xs) > 0:
        n = n + 1
    total = 0
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
