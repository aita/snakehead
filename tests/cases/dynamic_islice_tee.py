# snakehead: mode=python
"""islice(), tee() and compress() of values of any types: the errors are CPython's."""
import itertools
from itertools import compress, islice, tee


class Place:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        if self.n < 0:
            raise RuntimeError("no place")
        return self.n


def show(xs, *args):
    try:
        print(list(islice(xs, *args)))
    except Exception as e:
        print(type(e).__name__, e)


for args in [(1, 3), (None, 2), ("a", 2), (1.5, 2), (0, "b"), (0, 1.5), (True, 3), (-1, 3), (0, -1), (0, -2), (None, None), (0, 3, 2), (0, 3, 0), (0, 3, "x"), (0, 3, None),
             (Place(1), Place(3)), (Place(-1), 3), (0, Place(-1)), (2**70, 3), (0, 2**70), (5, 9), (3, 1), (), (1, 2, 3, 4), (0,), (2,), (None,), ("a",), (-5,), (0, None, 2)]:
    show([1, "b", 2.5, None], *args)
show(5, 1)
show(5, "a")

it = iter("abcdefg")
print(list(islice(it, 1, 4, 2)), list(it))
it = iter("abcdefg")
print(list(islice(it, 3)), list(it))
g = itertools.islice(itertools.count(10), 5, None, 3)
print(next(g), next(g), next(g))
print([k for k in islice({"a": 1, "b": 2}, 1)])

a, b = tee([1, "x", None])
print(next(a), list(b), list(a), list(a))
print([list(t) for t in itertools.tee(range(3), 3)], tee("ab", 0), len(tee("ab", True)))
for bad in ["a", 1.5, -1]:
    try:
        tee([1], bad)
    except Exception as e:
        print(type(e).__name__, e)
try:
    tee(3)
except TypeError as e:
    print(e)
p, q = tee(iter([1, 2, 3, 4]))
next(p)
r, s = tee(p)
print(next(p), next(r), list(s), list(q), list(p), list(r))
m = q.__copy__()
print(iter(q) is q, list(m))


def boom():
    yield 1
    raise ValueError("boom")


a, b = tee(boom())
for t in (a, b, a):
    try:
        print(list(t))
    except ValueError as e:
        print("ValueError", e)
x, y = tee(iter("abcd"))
print(list(zip(x, islice(y, 1, None))))
print(list(compress("abcdef", [1, 0, "", "x", None, 2.5])), list(itertools.compress([1, 2], [True])))
