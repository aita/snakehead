# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 15
"""Kept by the range proofs (R2): a store to the same list field in the loop."""


class Group:
    def __init__(self) -> None:
        self.items: list[int] = [1, 2, 3]

    def total(self, shorter: list[int]) -> int:
        total = 0
        for i in range(len(self.items)):
            self.items = shorter
            total += self.items[i]  # raises
        return total


def main() -> None:
    print(Group().total([9]))


if __name__ == "__main__":
    main()
