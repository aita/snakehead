# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 12
"""Kept by the range proofs (R1): the list assigned between the alias and the loop."""


def f(xs: list[int]) -> int:
    n = len(xs)
    xs = xs[:1]
    total = 0
    for i in range(n):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
