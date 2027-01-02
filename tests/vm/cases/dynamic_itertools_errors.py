# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The iterators of itertools: an exception of what they walk leaves them as they were, and what is no iterable is refused when they are made."""
from itertools import accumulate, chain, compress, count, cycle, dropwhile, filterfalse, groupby, starmap, takewhile, zip_longest
import itertools
n = 3
none = None
for name, f in [("compress", lambda: compress(none, [1])), ("filterfalse", lambda: filterfalse(None, n)), ("zl", lambda: zip_longest(n)), ("take", lambda: takewhile(None, n)), ("drop", lambda: dropwhile(None, n)), ("star", lambda: starmap(None, n)), ("grp", lambda: groupby(n)), ("acc", lambda: accumulate(n)), ("chain", lambda: chain(n)), ("cycle", lambda: cycle(n)), ("count", lambda: count("a"))]:
    try:
        f()
        print(name, "made")
    except TypeError as e:
        print(name, e)


class It:
    def __init__(self, bad=2):
        self.n = 0
        self.bad = bad

    def __iter__(self):
        return self

    def __next__(self):
        self.n += 1
        if self.n == self.bad:
            raise ValueError("x")
        if self.n > 6:
            raise StopIteration
        return self.n


def bad(x, y=0):
    if x == 4:
        raise KeyError(x)
    return x + y > 0


def run(c, times=11):
    out = []
    for _ in range(times):
        try:
            v = next(c)
            out.append((v[0], list(v[1])) if isinstance(c, groupby) else v)
        except (ValueError, KeyError, StopIteration, TypeError) as e:
            out.append(type(e).__name__)
    print(type(c), out)


run(chain(It(), [10], n, [11]))
run(chain.from_iterable([It(), "ab"]))
run(chain.from_iterable(It()), 3)
run(accumulate(It()))
run(accumulate(It(), bad))
run(accumulate(It(), initial=5))
run(accumulate([], initial=None), 2)
run(takewhile(bad, It()))
run(takewhile(lambda x: x < 3, It(0)))
run(dropwhile(bad, It()))
run(dropwhile(lambda x: x < 3, It()))
run(filterfalse(None, [0, 1, "", 2, None]), 5)
run(filterfalse(lambda x: bad(x) and x % 2, It()))
run(starmap(bad, [(1, 2), (4, 1), (3,), 5, [2, 3]]), 7)
run(compress(It(), [1, 1, 0, 1, 1, 1, 1]))
run(compress("abc", It()))
run(zip_longest(It(), "ab", [1]), 5)
run(zip_longest("ab", [1], fillvalue=n), 5)
run(zip_longest(), 2)
run(cycle(It()), 16)
run(cycle([]), 2)
run(groupby(It(), lambda x: x // 2))
run(groupby("aabbca"))
nan = float("nan")
run(groupby([nan, nan, 1, 1.0, True]))
g = groupby("aabbb")
k1, g1 = next(g)
k2, g2 = next(g)
print(list(g1), next(g2), k2, list(g2), next(g, "end"))
print(count(3), count(3, 2), count(2.5), next(count(1.5, 0.5)))
c = chain([1], [2])
print(iter(c) is c, isinstance(c, chain), chain.__name__)
