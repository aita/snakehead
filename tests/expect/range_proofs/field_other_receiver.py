# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 15
"""Kept by the range proofs (R2): a store through another receiver of the same class."""


class Group:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def total(self, other: "Group", shorter: list[int]) -> int:
        total = 0
        for i in range(len(self.items)):
            other.items = shorter
            total += self.items[i]  # raises: other is self at the call
        return total


def main() -> None:
    group = Group([1, 2, 3])
    print(group.total(group, [9]))


if __name__ == "__main__":
    main()
