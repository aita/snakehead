# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 10
"""Kept by the range proofs (R1): a counter bounded by another list's length."""


def f(xs: list[int], ys: list[int]) -> int:
    total = 0
    for i in range(len(xs)):
        total += ys[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3], [5, 6]))


if __name__ == "__main__":
    main()
