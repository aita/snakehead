# error: 5:1: generic generators and coroutines are not supported yet
from collections.abc import Generator, Iterator


def each[T](xs: list[T]) -> Iterator[T]:
    for x in xs:
        yield x
