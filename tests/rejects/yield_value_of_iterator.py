# error: 6:9: this yield's value is what send() passes: annotate the generator Generator[Y, S, R]
from collections.abc import Generator, Iterator


def g() -> Iterator[int]:
    x = yield 1
    print(x)
