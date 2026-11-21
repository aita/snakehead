# error: 6:20: this range() stop is not supported in a generator yet
from collections.abc import Iterator


def g(xs: list[int]) -> Iterator[int]:
    for i in range(len(xs)):
        yield xs[i]
