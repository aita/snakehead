# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): an inner range to n + 1."""


def f(xs: list[int]) -> int:
    total = 0
    n = len(xs)
    for i in range(n):
        for j in range(i, n + 1):
            total += xs[j]  # raises
    return total


def main() -> None:
    print(f([1, 2]))


if __name__ == "__main__":
    main()
