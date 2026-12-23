# error: 9:2: a decorator on a generator or an async function is not supported yet
from collections.abc import Callable, Iterator


def d(f: Callable[[int], Iterator[int]]) -> Callable[[int], Iterator[int]]:
    return f


@d
def g(n: int) -> Iterator[int]:
    yield n
