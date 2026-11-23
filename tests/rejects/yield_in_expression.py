# error: 6:10: yield is supported only as a statement or as the whole value of an assignment to a name
from collections.abc import Generator, Iterator


def g() -> Generator[int, int, None]:
    x = (yield 1) + 2
    print(x)
