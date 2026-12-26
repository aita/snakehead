# snakehead: dynamic
"""itertools given values of no known type: each is read only as far as what is made of it is."""

import copy
import itertools
from itertools import batched, compress, cycle, dropwhile, filterfalse, islice, pairwise, takewhile, tee


class Held:
    pass


def numbers(name, end=None):
    n = 0
    while end is None or n < end:
        print(name, n)
        yield n
        n += 1


def untyped(x):
    h = Held()
    h.x = x
    return h.x


def says(f, *args):
    try:
        x = f(*args)
        print(type(x).__name__, list(islice(x, 9)))
    except Exception as e:
        print(type(e).__name__ + ":", e)


n = untyped(numbers("n"))
print(list(islice(n, 2)), next(n))
print(list(islice(n, 1, 6, 2)), next(n))
print(list(takewhile(lambda x: x < 12, n)), next(n))
print(next(dropwhile(lambda x: x < 16, n)), next(filterfalse(lambda x: x % 5, n)))
print(next(compress(n, untyped([0, 1]))), next(pairwise(n)), next(batched(n, 3)))
c = cycle(untyped(numbers("c", 2)))
print(next(c), next(c), next(c), next(c), next(c))

t = untyped(tee(untyped(numbers("t", 4)), 1)[0])
a, b = tee(t)
print(next(a), next(b), next(t))
d = copy.copy(a)
print(list(a), list(b), list(t), list(d))
print(tee([1], 0), len(tee("ab", 3)))


def again():
    yield 1
    try:
        next(p)
    except RuntimeError as e:
        print("RuntimeError:", e)
    yield 2


p, q = tee(again())
print(list(p), list(q))


def odd(x):
    if x == 1:
        raise ValueError("one")
    return x < 3


# an exception of the function's does not end the iterator
w = takewhile(odd, [0, 1, 2, 3, 0])
print(next(w))
try:
    next(w)
except ValueError as e:
    print(e)
print(list(w), list(w))

for args in [(), (1, 2, 3, 4), (-1,), (-2,), (1, -2), (0, 2, 0), ("a",), (1, "x"), ("a", 2), (1.5,), (None,), (True,), (1, None, 2), (2**70,)]:
    says(islice, [1, 2, 3, 4], *args)
says(islice, 5, 1)
says(takewhile, 1, 5)
says(takewhile, 1, [5])
says(filterfalse, None, [0, 1, "", "a"])
says(compress, "abcdef", [1, 0, 1])
says(compress, [1], 2)
says(tee, 5)
says(tee, [1], -1)
says(tee, [1], "a")
says(cycle, [])
says(cycle, 5)
says(pairwise, "abc")
says(batched, "abc", 2)
says(batched, "abc", 0)
says(batched, "abc", "a")
for x in [islice([1], 1), takewhile(odd, []), dropwhile(odd, []), filterfalse(odd, []), compress([], []), cycle([]), pairwise([]), batched([], 1)]:
    print(type(x), iter(x) is x)
print(type(tee([])[0]), list(itertools.batched(iterable="abcd", n=2, strict=True)))
try:
    list(batched("abc", 2, strict=True))
except ValueError as e:
    print(e)
