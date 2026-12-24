# error: 6:2: a generator cannot be @noalloc
from collections.abc import Iterator
from snakehead.pragma import noalloc


@noalloc
def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i
