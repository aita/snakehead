# error: 12:18: iterating a Seq is not supported yet
# A user __iter__ is not called by a for loop yet, so a base's __init__ cannot reach a
# subclass's override through `for x in self`; when it is supported, this belongs in
# init_dispatch_more.
from collections.abc import Iterator


class Seq:
    def __init__(self) -> None:
        self.items = [1, 2]
        self.total = 0
        for x in self:
            self.total += x

    def __iter__(self) -> Iterator[int]:
        return iter(self.items)


class Other(Seq):
    def __iter__(self) -> Iterator[int]:
        return iter([10, 20])


def main() -> None:
    print(Seq().total, Other().total)


if __name__ == "__main__":
    main()
