# error: 9:5: items is defined twice in class Bag (first on line 6)
from collections.abc import Iterator


class Bag:
    def items(self) -> Iterator[int]:
        yield 1

    def items(self) -> Iterator[int]:
        yield 2


def main() -> None:
    for x in Bag().items():
        print(x)


if __name__ == "__main__":
    main()
