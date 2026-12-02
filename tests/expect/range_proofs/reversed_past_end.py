# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 10
"""Kept by the range proofs (R1): reversed(range(len(xs) + 1)) starts at len(xs)."""


def f(xs: list[int]) -> int:
    total = 0
    for i in reversed(range(len(xs) + 1)):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2]))


if __name__ == "__main__":
    main()
