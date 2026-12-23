"""next() of an iterator known only by its type may resume any generator, whatever it yields:
the zip() that first() reads yields tuples, and resumes ints(), which yields integers. So first()
and ints() are on a cycle and warned."""
from collections.abc import Iterator


def first(pairs: Iterator[tuple[int, int]]) -> int:
    return next(pairs, (0, 0))[0]


def ints(pairs: Iterator[tuple[int, int]]) -> Iterator[int]:
    yield first(pairs)


def start() -> Iterator[int]:
    yield 1


it = start()
for _ in range(3):
    it = ints(zip(it, [1]))
print(next(it))
