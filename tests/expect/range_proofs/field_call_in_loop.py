# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 15
"""Kept by the range proofs (R2): a call in the loop of a field path (R3 covers it)."""


class Group:
    def __init__(self) -> None:
        self.items: list[int] = [1, 2, 3]

    def total(self) -> int:
        total = 0
        for i in range(len(self.items)):
            self.shrink()
            total += self.items[i]  # raises
        return total

    def shrink(self) -> None:
        self.items.pop()


def main() -> None:
    print(Group().total())


if __name__ == "__main__":
    main()
