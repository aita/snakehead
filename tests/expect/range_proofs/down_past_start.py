# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 10
"""Kept by the range proofs (R1): range(len(xs) - 1, -2, -1) reaches -1, then -2 on a list of one."""


def f(xs: list[int]) -> int:
    total = 0
    for i in range(len(xs) - 1, -3, -1):
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1]))


if __name__ == "__main__":
    main()
