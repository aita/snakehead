# error: 7:12: return with a value in a generator annotated Iterator[T]: annotate it Generator[Y, S, R]
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    yield 1
    return 5
