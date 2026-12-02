# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 20
"""Kept by the range proofs (R1): a method that pops a list it holds, in the loop's body."""


class Holder:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def drop(self) -> None:
        self.items.pop()


def f(xs: list[int]) -> int:
    h = Holder(xs)
    total = 0
    for i in range(len(xs)):
        h.drop()
        total += xs[i]  # raises
    return total


def main() -> None:
    print(f([1, 2, 3, 4]))


if __name__ == "__main__":
    main()
