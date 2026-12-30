# SPDX-License-Identifier: MIT
"""itertools: every size of the combinatoric ones, islice()'s steps and what it leaves, old groups of groupby()."""

import itertools as it


print([x for x in it.product([1, 2], [3, 4], [5, 6])])
print([x for x in it.product([1, 2], repeat=2)])
print([x for x in it.product([1, 2], repeat=0)])
print([x for x in it.product([1, 2], [0][:0])])
print([x for x in it.product([1, 2, 3])])
for r in range(5):
    print([x for x in it.permutations([1, 2, 3], r)])
    print([x for x in it.combinations([1, 2, 3, 4], r)])
    print([x for x in it.combinations_with_replacement([1, 2, 3], r)])
for lo, hi, by in [
    (0, 5, 1),
    (2, 5, 1),
    (5, 2, 1),
    (1, 9, 3),
    (0, 20, 4),
    (3, 4, 2),
    (0, 0, 1),
    (4, 1, 3),
    (0, 10, 7),
]:
    src = iter(list(range(10)))
    print([x for x in it.islice(src, lo, hi, by)])
    print(next(src, None))
src = iter(list(range(10)))
print([x for x in it.islice(src, 2, None, 3)])
print([x for x in it.islice(list(range(6)), 2, None)])
g = it.groupby([1, 1, 2, 3, 3, 3, 1])
k, a = next(g)
print(k, next(a))
k, b = next(g)
print(k, [x for x in a], [x for x in b], [x for x in b])
for k, a in g:
    print(k, [x for x in a])
nan = float("nan")
for q, h in it.groupby([nan, nan, 1.0, 1.0]):
    print(q, len([x for x in h]))
print([x for x in it.zip_longest([1, 2, 3], [4], fillvalue=0)])
print([x for x in it.zip_longest([1], [4, 5, 6])])
print([x for x in it.zip_longest([1][:0], [4][:0])])
g = it.groupby([1, 1, 2, 2, 3], key=lambda x: x)
k, a = next(g)
k, b = next(g)
k, c = next(g)
print([x for x in b], [x for x in c], [x for x in a], [x for x, q in g])
