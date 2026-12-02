# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 11
"""Kept by the range proofs (R1): a comprehension that pops, in the loop's body."""


def f(xs: list[int]) -> int:
    total = 0
    for i in range(len(xs)):
        popped = [xs.pop() for _ in range(1)]
        total += xs[i] + popped[0]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3, 4]))


if __name__ == "__main__":
    main()
