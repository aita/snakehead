# error: 6:5: a yield or await in an assignment target is not supported
from collections.abc import Generator


def g(xs: list[int]) -> Generator[int, int, None]:
    xs[(yield 0)] = 1
