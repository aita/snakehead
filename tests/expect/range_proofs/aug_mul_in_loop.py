# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): ys *= 0 through another name, in the loop's body."""


def f(xs: list[int]) -> int:
    ys = xs
    total = 0
    for i in range(len(xs)):
        ys *= 0
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
