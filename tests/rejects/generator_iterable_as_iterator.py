# error: 10:12: expected Iterator[int], got Iterable[int]
from collections.abc import Iterable, Iterator


def count() -> Iterable[int]:
    yield 1


def again() -> Iterator[int]:
    return count()


print(next(again()))
