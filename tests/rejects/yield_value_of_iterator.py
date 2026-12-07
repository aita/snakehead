# error: 6:9: this yield's value is None (the send type of an Iterator[Y], as mypy and ty type it), and a local that holds only None is not supported: annotate the generator Generator[Y, S, R] to be sent values, or yield as a statement
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    x = yield 1
    print(x)
