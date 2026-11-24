# error: 5:5: a generator or async function nested in a function is not supported yet
from collections.abc import Iterator

def f(n: int) -> list[int]:
    def g() -> Iterator[int]:
        yield n
    return [x for x in g()]
