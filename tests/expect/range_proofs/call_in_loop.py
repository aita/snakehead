# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 15
"""Kept by the range proofs (R1): a call that pops, in the loop's body."""


def shrink(ys: list[int]) -> None:
    ys.pop()


def f(xs: list[int]) -> int:
    total = 0
    for i in range(len(xs)):
        shrink(xs)
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3, 4]))


if __name__ == "__main__":
    main()
