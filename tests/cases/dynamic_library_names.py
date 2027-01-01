# snakehead: mode=python
"""A library function under another name, given by an assignment at the module's top."""
import functools
import itertools
import math

islice = itertools.islice
icount = itertools.count
joined = itertools.chain
fold = functools.reduce
root = math.sqrt


def first(n):
    return list(islice(icount(3), n))


print(first(4), list(islice([1, 2, 3, 4, 5], 1, None, 2)), list(islice("abcdef", 2)))
print(list(joined([1], "ab")), root(9), fold(lambda a, b: a + b, [1, 2, 3]))
print(list(itertools.islice(itertools.count(1), 2)))
