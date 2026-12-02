# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 13
"""Kept by the range proofs (R1): an alias used in a while loop whose body pops."""


def f(xs: list[int]) -> int:
    total = 0
    k = 0
    n = len(xs)
    while k < 2:
        for i in range(n):
            total += xs[i]  # raises
        xs.pop()
        k += 1
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
