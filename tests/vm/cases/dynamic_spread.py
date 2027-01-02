# SPDX-License-Identifier: MIT
# snakehead: mode=python
# *args and **kwargs of dynamic code: parameters, spread arguments, displays with * and **, and
# CPython's errors of binding them.
def f(a, *rest, k=1, **kw):
    return (a, rest, k, kw)
class P:
    def __init__(self, x, *ys, **zs):
        self.x = x
        self.ys = ys
        self.zs = zs
    def m(self, *args, **kw):
        return [self.x, args, kw, len(args), sorted(kw.items())]
def main():
    a = [1, 2]
    x = (3, 4)
    b = [0, *a, *x]
    print(b, (*a, 9), {*a, 1}, {"q": 1, **{"q": 2, "r": 3}})
    print(f(*a), f(*a, k=5, z=6), f(1, z=2), f(*x, **{"k": 7, "w": 8}))
    p = P(1, 2, 3, u=4)
    print(p.x, p.ys, p.zs, p.m(*a, **{"b": 1, "a": 2}), p.m())
    q = P(*a, **{"n": 1})
    print(q.x, q.ys, q.zs)
    g = f
    print(g(1, 2, 3, j=4), g(*a, **{"k": 0}))
    try:
        f(1, **{"a": 2})
    except TypeError as e:
        print(e)
    try:
        g(k=2)
    except TypeError as e:
        print(e)
    print(max(*a, 7), sorted(*[[3, 1, 2]], **{"reverse": True}))
    def h(u, *v, **w):
        return (u, v, w)
    print(h(1), h(*a, c=1))
    for bad in [lambda: f(1, **{1: 2}), lambda: f(*3), lambda: f(**[1]), lambda: f(1, k=1, **{"k": 2})]:
        try:
            bad()
        except TypeError as e:
            print("TypeError")
    print({**{"a": 1}, "b": 2, **{"a": 3}}, [*"ab", *{"k": 1}], (*range(3),))


if __name__ == "__main__":
    main()
