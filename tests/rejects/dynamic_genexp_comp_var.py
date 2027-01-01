# error: 7:13: a generator expression that reads i, a comprehension's variable, is supported in dynamic code only where it is used up at once (tuple(...), sum(...), a for clause): CPython reads i as the generator runs
# SPDX-License-Identifier: MIT
# snakehead: mode=python


def f():
    return [(x + i for x in [1, 2]) for i in range(3)]


# each reads the last i: [[3, 4], [3, 4], [3, 4]] under CPython
print([list(g) for g in f()])
