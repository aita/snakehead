# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 13
"""Kept by the range proofs (R1): ys *= 0 through another name, between the alias and the loop."""


def f(xs: list[int]) -> int:
    ys = xs
    n = len(xs)
    ys *= 0
    total = 0
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
