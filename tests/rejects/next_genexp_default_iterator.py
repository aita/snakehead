# error: 12:28: next() of a generator expression over this Iterator[int] with a default that is not a constant or a local of this function alone is not supported yet (CPython evaluates the default after the iterable): assign the iterator to a variable first
from collections.abc import Iterator

total = 0


def items(n: int) -> Iterator[int]:
    yield n


def main() -> None:
    print(next((x for x in items(3) if x > 5), total))


main()
