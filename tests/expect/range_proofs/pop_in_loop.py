# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): a pop in the loop's body."""


def f(xs: list[int]) -> int:
    total = 0
    n = len(xs)
    for i in range(n):
        xs.pop()
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3, 4]))


if __name__ == "__main__":
    main()
