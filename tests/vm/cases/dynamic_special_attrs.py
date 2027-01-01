# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Special methods given as class attributes, which the operators find on the class."""


def same(self, other):
    return self.k == other.k


class A:
    __eq__ = same
    __lt__ = lambda self, o: self.k < o.k

    def __init__(self, k):
        self.k = k

    def __add__(self, o):
        return A(self.k + (o.k if isinstance(o, A) else o))

    __radd__ = __add__
    __len__ = lambda self: self.k
    __str__ = lambda self: "A" + str(self.k)
    __repr__ = __str__
    __call__ = lambda self, a, b=2: (a, b, self.k)
    __getitem__ = lambda self, i: i * self.k
    __hash__ = lambda self: 3


class B(A):
    pass


def go(a, b):
    print(a == b, a != b, a < b, a > b, a + b, b + 3, 3 + b, len(a), a, [b], a(1), b(1, b=4), a[2], hash(a))
    print(sorted([b, a]), a in [b], {a: 1}, bool(a))


go(A(1), A(2))
go(B(1), B(1))
x, y = A(1), A(1)
print(x == y, x + y, 3 + x, len(x), x(5), x[4], str(x), repr(x))
