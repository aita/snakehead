# SPDX-License-Identifier: MIT
# snakehead: mode=python
# itertools.groupby() over values that are not equal to themselves, and values of several types.
import itertools


class Never:
    def __eq__(self, other):
        return False

    def __hash__(self):
        return 1

    def __repr__(self):
        return "Never"


def groups(xs, key=None):
    return [(k, [x for x in g]) for k, g in itertools.groupby(xs, key)]


nan = float("nan")
print(groups([nan, 1.0]), groups([1.0, 1, nan, "b"]), groups([Never(), 2, Never()]))
print(groups([1, "a", "a", None]), groups([1, 2, 4, 5, 6], lambda n: n % 2))
print([k for k, g in itertools.groupby([nan, 2, 2, "x"])])
one = Never()
print(groups([nan, nan]), groups([one, one, Never()]), groups(["a", nan, nan, 1]), groups([(nan, "a"), (nan, "a")]))
old = list(itertools.groupby([1, 1, 2]))
print([(k, list(g)) for k, g in old])
both = itertools.groupby([1, 1, 2, 2])
k, g = next(both)
print(k, next(g), next(both)[0], list(g))
