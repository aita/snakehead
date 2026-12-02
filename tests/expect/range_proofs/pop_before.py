# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): a pop between the length alias and the loop."""


def f(xs: list[int]) -> int:
    total = 0
    n = len(xs)
    xs.pop()
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
