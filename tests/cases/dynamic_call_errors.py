# SPDX-License-Identifier: MIT
# snakehead: mode=python
# CPython's TypeErrors of functions and methods called as values with wrong arguments: positional-only ones
# by keyword, a name near a parameter's, too many with keyword-only ones given
def f0():
    pass


def f1(a, /, b, *, c, d=1):
    pass


def f2(a=1, *r, k, **kw):
    pass


def f3(a=1):
    pass


def f4(*, k=1, j=2):
    pass


def f5(count, name_of, /, data, verbose=False):
    pass


class A:
    def m(self, a, *, k=1):
        pass

    def n(self):
        pass

    @classmethod
    def c(cls, a, b=1):
        pass


def main():
    def inner(q, *, w):
        pass

    a = A()
    for f in [f0, f1, f2, f3, f4, f5, a.m, a.n, a.c, inner, lambda z: z]:
        for args in ((), (1,), (1, 2), (1, 2, 3)):
            for kw in ({}, {"zz": 1}, {"a": 5}, {"k": 5}, {"k": 1, "j": 2}, {"c": 1, "b": 2}, {"b": 1, "a": 2}, {"w": 1}, {"dat": 1}, {"Verbose": 1, "data": 2}, {"name_of": 1, "count": 2}):
                try:
                    f(*args, **kw)
                    print(args, kw, "ok")
                except TypeError as e:
                    print(args, kw, e)


main()
