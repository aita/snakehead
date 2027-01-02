# snakehead: mode=python
# The functions of itertools with a predicate, count() of floats, and generators given to the others.
from itertools import takewhile, dropwhile, filterfalse, compress, islice, count, pairwise, batched, cycle, permutations, product, tee
print(list(takewhile(str.isalpha, "ab1c")), list(dropwhile(str.isalpha, "ab1c")), list(filterfalse(None, [0, 1, "", "a"])), list(filterfalse(lambda x: x % 2, range(5))))
print(list(compress("abcd", [1, 0, "x", None])), list(islice(count(0.5, 0.25), 3)), list(islice(count(3), 2)), list(zip(count(), "ab")), next(count(1)))
def f(g):
    yield from g
print(list(pairwise(f("abc"))), list(batched(f([1, "b", 2.5]), 2)), list(islice(cycle(f([1, None])), 3)), len(list(permutations(f("abc")))), list(product(f([1]), f("a"))), [list(t) for t in tee(f([1, "z"]))])
