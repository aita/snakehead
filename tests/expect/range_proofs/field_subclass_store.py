# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 15
"""Kept by the range proofs (R2): a store to the field through a subclass receiver."""


class Group:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def total(self, other: "Sub", shorter: list[int]) -> int:
        total = 0
        for i in range(len(self.items)):
            other.items = shorter
            total += self.items[i]  # raises: other is self at the call
        return total


class Sub(Group):
    pass


def main() -> None:
    sub = Sub([1, 2, 3])
    print(sub.total(sub, [9]))


if __name__ == "__main__":
    main()
