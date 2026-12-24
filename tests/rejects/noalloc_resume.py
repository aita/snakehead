# error: 13:5: longest is claimed @noalloc (line 10), but this resumes a generator, which may do anything
from collections.abc import Iterator
from snakehead.pragma import noalloc


def words(n: int) -> Iterator[str]:
    yield "a" * n


@noalloc
def longest(g: Iterator[str]) -> float:
    t = 0.0
    for x in g:
        t = t if t > 5.0 else 1.5
    return t


print(longest(words(3)))
