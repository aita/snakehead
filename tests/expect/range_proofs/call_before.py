# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 16
"""Kept by the range proofs (R1): a call that pops, between the alias and the loop."""


def shrink(ys: list[int]) -> None:
    ys.pop()


def f(xs: list[int]) -> int:
    n = len(xs)
    shrink(xs)
    total = 0
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
