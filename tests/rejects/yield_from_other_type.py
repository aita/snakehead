# error: 10:16: yield from a generator of int in a generator of str is not supported yet
from collections.abc import Generator, Iterator


def ints() -> Iterator[int]:
    yield 1


def strs() -> Iterator[str]:
    yield from ints()
