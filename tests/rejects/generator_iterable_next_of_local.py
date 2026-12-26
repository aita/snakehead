# error: 10:12: next() takes an Iterator, and this is an Iterable
from collections.abc import Iterable, Iterator


def count() -> Iterable[int]:
    yield 1


it = count()
print(next(it))
