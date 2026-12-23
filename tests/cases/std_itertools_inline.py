"""itertools calls written inline where all their elements are taken (list(), sorted()...), and
starmap (a function of two arguments), against CPython's."""

import itertools
from itertools import batched, islice, starmap


def add(a: int, b: int) -> int:
    return a + b


def label(n: int, s: str) -> str:
    return s * n


def main() -> None:
    print(list(itertools.islice([1, 2, 3, 4], 2)))
    print(list(itertools.combinations([1, 2, 3], 2)))
    print(list(itertools.permutations([1, 2, 3], 2)))
    print(list(itertools.batched([1, 2, 3, 4, 5], 2)))
    print(list(islice("abcdef", 1, 5, 2)), list(batched("abcde", 3)))
    print(sorted(itertools.permutations([3, 1], 2)), sum(itertools.islice([5, 6, 7], 2)))
    print(list(itertools.starmap(add, [(1, 2), (3, 4)])))
    print(list(starmap(label, [(2, "ab"), (0, "x"), (1, "y")])))
    print(list(starmap(add, zip([1, 2, 3], [10, 20, 30]))))
    it = starmap(lambda a, b: a * b, [(2, 3), (4, 5)])
    print(next(it), next(it), next(it, -1))


main()
