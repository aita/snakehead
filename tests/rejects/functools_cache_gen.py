# error: 6:2: a cached generator
from collections.abc import Iterator
from functools import cache, lru_cache


@cache
def f(x: int) -> Iterator[int]:
    yield x


print(list(f(1)))
