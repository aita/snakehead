# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Calls with *args and **kwargs handed on: their order, their errors and what the callee may change."""


def deco(f):
    def w(*a, **k):
        return f(*a, **k)

    return w


@deco
def g(x, y=2, *, z=3):
    return (x, y, z)


@deco
def many(*a, **k):
    return (a, k)


def two(a, b):
    return (a, b)


def posonly(a, /, **k):
    return (a, k)


class C:
    def __init__(self, x, y=0):
        self.x = x
        self.y = y

    def __call__(self, *a, **k):
        return (self.x, a, k)

    def m(self, a, b=1):
        return (self.x, a, b)


def show(f, *a, **k):
    try:
        print(f(*a, **k))
    except TypeError as e:
        print("TypeError", e)


show(g, 1)
show(g, 1, 5)
show(g, 1, z=9)
show(g, z=9, x=4)
show(g)
show(g, 1, 2, 3)
show(g, 1, x=1)
show(g, 1, q=1)
show(many)
show(many, 1, 2, a=3)
show(two, b=1, a=2)
show(two, 1)
show(two, *[1, 2])
show(posonly, 1, a=2)
show(posonly, a=2)
show(C(5), 1, k=2)
show(C(5).m, 7)
show(C(5).m, b=7, a=1)
show(max, 1, 5, 2)
show(sorted, [3, 1], reverse=True)
show(dict, a=1)
show(5)
print(show.__name__, C(*(1,), **{"y": 3}).y)
d = {"a": 1, "b": 2}
print(two(**d), two(*(1,), **{"b": 4}), two(*[], **d))
big = list(range(30))
print(many(*big, **{"k" + str(i): i for i in big}))
print(many(*big[:10], **{"k" + str(i): i for i in range(6)}))


def bad(m):
    try:
        print(two(**m))
    except TypeError as e:
        print("TypeError", e)


bad({1: 2})
bad({"a": 1, "c": 2})
bad({"a": 1, "b": 2, "": 3})


def grow(*a, **k):
    k["n"] = 1
    return k


k = {"m": 0}
print(grow(**k), k)
l = [1, 2]


def clear(a, b):
    l.clear()
    return (a, b)


print(clear(*l), l)
grown = {"p": 1}
print(many(**grown, q=grown.update(r=2)), many(**grown, **{"s": grown.pop("p")}), grown)
