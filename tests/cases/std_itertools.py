"""itertools from snakehead's standard modules (stdlib/itertools.py), against CPython's."""

import itertools
from collections.abc import Iterator
from itertools import accumulate, chain, count, islice, pairwise, permutations


def squares() -> Iterator[int]:
    n = 0
    while True:
        yield n * n
        n += 1


def main() -> None:
    c = count(10, 5)
    print(next(c), next(c), next(c))
    first = islice(squares(), 5)
    print([x for x in first])
    some = islice([1, 2, 3, 4, 5, 6, 7, 8, 9], 2, 8, 3)
    print([x for x in some])
    tail = islice("abcdefg", 4, None)
    print([x for x in tail])
    cyc = itertools.cycle("ab")
    print([next(cyc) for _ in range(5)])
    print([x for x in itertools.repeat("x", 3)], [x for x in itertools.repeat(1, -2)])
    print([x for x in chain([1, 2], [3], [4, 5])])
    print([x for x in accumulate([1, 2, 3, 4])], [x for x in accumulate([3, 1, 4], larger)])
    print([x for x in accumulate([1.5, 2.5], initial=10.0)], [x for x in accumulate(["a", "b", "c"])])
    print([x for x in accumulate([1, 2, 3], lambda a, b: a * b)])
    print([p for p in pairwise("abcd")], [p for p in pairwise([1])])
    print([b for b in itertools.batched([1, 2, 3, 4, 5], 2)])
    print([x for x in itertools.takewhile(lambda x: x < 5, [1, 4, 6, 3])])
    print([x for x in itertools.dropwhile(lambda x: x < 5, [1, 4, 6, 3])])
    print([x for x in itertools.filterfalse(lambda x: x % 2 == 0, range_list(10))])
    print([x for x in itertools.compress("abcdef", [True, False, True, True])])
    print([p for p in permutations([1, 2, 3], 2)])
    print([p for p in permutations("abc")])
    print([p for p in itertools.combinations("abcd", 2)], [p for p in itertools.combinations([1], 2)])
    print([p for p in itertools.combinations_with_replacement("abc", 2)])
    print([p for p in itertools.product([1, 2], [3, 4])])
    print([p for p in itertools.product("ab", repeat=2)])
    ts = itertools.tee([1, 2, 3], 3)
    print(next(ts[0]), next(ts[0]), [x for x in ts[1]], next(ts[0]), [x for x in ts[2]])


def larger(a: int, b: int) -> int:
    return a if a > b else b


def range_list(n: int) -> list[int]:
    return [i for i in range(n)]


if __name__ == "__main__":
    main()
