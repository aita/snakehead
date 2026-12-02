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
    # groupby: runs of equal keys; advancing it ends the group before (CPython's id check)
    none: list[int] = []
    print([(k, [x for x in g]) for k, g in itertools.groupby("aabbbcaa")])
    print([(k, [x for x in g]) for k, g in itertools.groupby([1, 3, 2, 4, 5, 7, 9], key=lambda x: x % 2)])
    print([(k, [x for x in g]) for k, g in itertools.groupby([0.0, -0.0, 1.5, 1.5])])
    print([k for k, _ in itertools.groupby([(1, "a"), (1, "a"), (2, "b")])], [k for k, _ in itertools.groupby(none)])
    groups = itertools.groupby([1, 1, 2, 2, 2, 3])
    g1 = next(groups)
    g2 = next(groups)
    print(g1[0], [x for x in g1[1]], g2[0], next(g2[1]), [x for x in groups][0][0], [x for x in g2[1]])
    # an old group held while groupby advances: it stops, and the new group loses no element
    held = itertools.groupby("aabbcc")
    ka = next(held)
    print(ka[0], next(ka[1]))
    kb = next(held)
    print(kb[0], [x for x in ka[1]], next(kb[1]), [x for x in ka[1]], [x for x in kb[1]])
    kc = next(held)
    print(kc[0], [x for x in kb[1]], [x for x in kc[1]], [k for k, _ in held])
    # nan keys end (each nan a group of its own, as CPython's distinct nan objects)
    nan = float("nan")
    print([(k, [x for x in g]) for k, g in itertools.groupby([nan, 1.0, 1.0, -nan, nan * 0.0, 2.0])])
    print([len([x for x in g]) for _, g in itertools.groupby([0.5, 1.5, 2.5, 3.5], key=lambda x: x * nan)])
    print([k for k, _ in itertools.groupby([float("inf") - float("inf"), 0.0 * float("inf")])])
    # zip_longest of two iterables, the shorter filled
    print([p for p in itertools.zip_longest([1, 2, 3], [4], fillvalue=0)], [p for p in itertools.zip_longest("ab", "wxyz")])
    print([p for p in itertools.zip_longest(none, [5])], [p for p in itertools.zip_longest(none, none)])
    print([p for p in itertools.zip_longest(islice(itertools.count(), 3), [10], fillvalue=-1)])


def larger(a: int, b: int) -> int:
    return a if a > b else b


def range_list(n: int) -> list[int]:
    return [i for i in range(n)]


if __name__ == "__main__":
    main()
