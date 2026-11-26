# error: 6:5: n is assigned again: a nested generator sharing it is not supported yet (copy it into a local first)
from collections.abc import Iterator

def f(k: int) -> list[int]:
    n = k
    def g() -> Iterator[int]:
        yield n
    n = 2
    return [x for x in g()]
