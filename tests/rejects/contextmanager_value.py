# error: 10:6: contextmanager is supported only as a decorator (@contextmanager)
from collections.abc import Iterator
from contextlib import contextmanager


def numbers() -> Iterator[int]:
    yield 1


cm = contextmanager(numbers)
