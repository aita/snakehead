# error: 7:1: @contextmanager of an async def is not supported
from collections.abc import Iterator
from contextlib import contextmanager


@contextmanager
async def numbers() -> Iterator[int]:
    return iter([1])
