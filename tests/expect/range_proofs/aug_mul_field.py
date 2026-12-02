# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 17
"""Kept by the range proofs (R1): b.items *= 0 in the loop's body."""


class Box:
    def __init__(self, items: list[int]) -> None:
        self.items = items


def f(xs: list[int]) -> int:
    b = Box(xs)
    total = 0
    for i in range(len(xs)):
        b.items *= 0
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([10, 20, 30, 40]))


if __name__ == "__main__":
    main()
