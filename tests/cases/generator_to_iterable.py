# A Generator given to the functions of itertools that take an Iterable[T].
from collections.abc import Generator
from itertools import pairwise, islice


def gen(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield i


print(list(pairwise(gen(4))), list(islice(gen(9), 2)))
