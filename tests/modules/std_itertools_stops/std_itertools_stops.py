# SPDX-License-Identifier: MIT
"""A StopIteration that a function given to one of itertools' iterators raises is the iterator's end, as of C's."""
import itertools


def stops(x: int) -> bool:
    if x == 3:
        raise StopIteration
    return True


def main() -> None:
    a = [1, 2, 3, 4]
    print([x for x in itertools.takewhile(stops, a)])
    print([x for x in itertools.islice(itertools.takewhile(stops, a), 7)])
    print([x for x in itertools.islice(itertools.accumulate(a, lambda x, y: x + stops(y)), 7)])
    print([x for x in itertools.filterfalse(lambda x: not stops(x), a)])
    held = itertools.takewhile(stops, a)   # (no loop: the iterator itself)
    print(next(held), next(held), next(held, 0))


main()
