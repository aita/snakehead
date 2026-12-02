# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 13
"""Kept by the range proofs (R1): a pop through another name of the list."""


def f(xs: list[int]) -> int:
    ys = xs
    n = len(xs)
    ys.pop()
    total = 0
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
