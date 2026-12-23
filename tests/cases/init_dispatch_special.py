"""A base's __init__ that iterates self or takes len(self) runs the subclass's __iter__ or __len__
(two-phase construction)."""

from collections.abc import Iterator


class Seq:
    def __init__(self) -> None:
        self.items = [1, 2]
        self.total = 0
        self.n = 0
        for x in self:
            self.total += x
        self.n = len(self)

    def __iter__(self) -> Iterator[int]:
        return iter(self.items)

    def __len__(self) -> int:
        return len(self.items)


class Other(Seq):
    def __iter__(self) -> Iterator[int]:
        return iter([10, 20])


class Longer(Seq):
    def __len__(self) -> int:
        return 10


def main() -> None:
    print(Seq().total, Other().total, Longer().total)
    print(Seq().n, Other().n, Longer().n)


main()
