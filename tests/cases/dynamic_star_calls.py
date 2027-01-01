# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""f(*xs) of a tuple, a list, which the call may change, and other iterables; partial, starmap, attrgetter and Template."""
import functools
import itertools
import operator
import string


def f(*a, **k):
    return a, sorted(k.items())


def g(a, b=2, *c, d=4):
    return a, b, c, d


class C:
    def __init__(self, x, y=1):
        self.x = x
        self.y = y

    def m(self, *a):
        return (self.x, self.y) + a


def grows(xs, *a):
    xs.append(9)
    return len(xs), a


def tries(h, *a, **k):
    try:
        print(h(*a, **k))
    except Exception as e:
        print(type(e).__name__, e)


xs = [1, 2, 3]
t = (4, 5)
print(f(*xs), f(*t), f(*xs, *t), f(*()), f(*[]), f(*xs, k=1), f(*t, **{"z": 2}), f(*"ab"), f(*{7: 1}), f(*(i for i in t)))
print(g(*xs), g(*t), g(*t, d=1), g(1, *t))
print(grows(xs, *xs), xs)
ys = [xs, 1]
print(grows(*ys)[0], len(xs))
print(C(*t).m(*t), C(*[1]).m(*xs[:2]))
print(max(*t), min(*xs), print(*t), pow(*(2, 3)), [].append(*[1]))
tries(g)
tries(g, *())
tries(C, *(1, 2, 3))
tries(f, *t, q=1)
for bad in (5, None):
    try:
        f(*bad)
    except TypeError:
        print("TypeError")
p = functools.partial(g, 1, d=7)
print(p(), p(3), p(3, 4, d=8), functools.partial(g, 1)(), functools.partial(g)(1, d=3), functools.partial(p, 5)())
print(list(itertools.starmap(operator.mul, [(1, 2), (3, 4)])), list(itertools.starmap(max, [[1, 2], (3, 4)])))
print(list(itertools.starmap(pow, [(2, 3), (3, 2, 5)])))
print(operator.attrgetter("x")(C(5)), operator.attrgetter("x", "y")(C(5)), operator.attrgetter("x.real")(C(5)))
tries(operator.attrgetter("nope"), C(5))
w = string.Template("$a ${b} $$")
print(w.substitute(a=1, b=2), w.substitute({"a": 3, "b": 4}), w.safe_substitute(a=1), w.get_identifiers(), w.is_valid())
w.template = "$b $"
print(w.is_valid(), w.safe_substitute(b=5))
tries(w.substitute, b=5)
