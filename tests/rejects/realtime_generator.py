# error: 6:2: a generator cannot be @realtime
from collections.abc import Iterator
from snakehead import realtime


@realtime
def count(n: int) -> Iterator[int]:
    for i in range(n):
        yield i
