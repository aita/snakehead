# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 16
"""Kept by the range proofs (R2): the local holding a list field is reassigned."""


class Group:
    def __init__(self, items: list[int]) -> None:
        self.items = items


def total(first: Group, second: Group) -> int:
    total = 0
    for i in range(len(first.items)):
        first = second
        total += first.items[i]  # raises
    return total


def main() -> None:
    print(total(Group([1, 2, 3]), Group([9])))


if __name__ == "__main__":
    main()
