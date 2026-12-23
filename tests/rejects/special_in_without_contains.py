# error: 18:16: `in` on a Bag without a __contains__ is not supported yet
from collections.abc import Iterator


class Bag:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def __iter__(self) -> Iterator[int]:
        for x in self.xs:
            yield x


def main() -> None:
    b = Bag([1])
    for x in b:
        print(x)
    print(1 in b)


main()
