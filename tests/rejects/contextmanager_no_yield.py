# error: 7:1: a @contextmanager function must be a generator
from collections.abc import Iterator
from contextlib import contextmanager


@contextmanager
def numbers() -> Iterator[int]:
    return iter([1])


with numbers() as n:
    print(n)
