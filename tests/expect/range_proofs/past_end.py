# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 10
"""Kept by the range proofs (R1): xs[i + 1] under range(len(xs)) reaches len(xs)."""


def f(xs: list[int]) -> int:
    total = 0
    for i in range(len(xs)):
        total += xs[i + 1]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
