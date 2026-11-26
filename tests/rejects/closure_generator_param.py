# error: 6:28: a closure in a generator sharing the parameter step, which changes
from collections.abc import Callable, Iterator


def gen(step: int) -> Iterator[int]:
    f: Callable[[], int] = lambda: step * 2
    yield f()
    step = 7
    yield f()
