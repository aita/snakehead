"""A generator, hinted as one, where a generic function takes an Iterable[T]."""

from collections.abc import Generator, Iterator
from itertools import chain, islice, pairwise


def upto(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield i


def words() -> Iterator[str]:
    yield "a"
    yield "b"


def echo() -> Generator[str, int, None]:
    got = yield "start"
    yield f"got {got}"


print(list(islice(upto(5), 2)), list(islice(upto(9), 1, None, 3)), list(islice(words(), 1)))
print(list(pairwise(upto(4))), list(chain(upto(2), upto(3))))
e = echo()
print(next(e), e.send(5))
