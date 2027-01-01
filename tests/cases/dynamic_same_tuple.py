# snakehead: mode=python
"""A tuple times 1, a slice that is all of it and a sum with an empty one are the tuple itself, as in CPython."""
from collections import namedtuple


def same(a, n, lo, hi, step, b):
    return a * n is a, n * a is a, a[lo:hi:step] is a, tuple(a) is a, a + b is a, b + a is a


a = (1, 2, 3)
e = ()
z = a[3:]
print(a*1 is a, a[:] is a, a+() is a, ()+a is a, 1*a is a, a[0:] is a, a[0:3] is a, a[::1] is a, tuple(a) is a, a*True is a, z*5 is z)
print(a[1:] is a, a*2 is a, a+a is a, a[::-1] is a, a[::-1], a*2, a+(4,), a*0, a*-1)
print(same((4, 5), 1, 0, 9, None, ()), same((4, 5), 2, 0, 1, 1, (6,)), same((4, 5), True, None, None, 1, ()), same((4,), 1, None, None, -1, ()))
P = namedtuple("P", "x y")
p = P(1, 2)
print(p*1 is p, p[:] is p, p+() is p, p*1, p[:], type(p*1).__name__, type(p[:]).__name__, type(p+()).__name__, type(()+p).__name__)
