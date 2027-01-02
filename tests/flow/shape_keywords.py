# SPDX-License-Identifier: MIT
# snakehead: mode=python
# `**kwargs` by its names, a call that passes it on, f(*t) of a tuple, an object that is called, and the
# default that no call takes.


class Surface:
    def __init__(self, **kwargs):
        self.base = kwargs.get("base", (1, 1, 1))
        self.spec = kwargs.get("spec", 0.2)
        self.rest = 1.0 - self.spec
        self.name = kwargs["name"] if "name" in kwargs else None


class Checker(Surface):
    def __init__(self, **kwargs):
        Surface.__init__(self, **kwargs)
        self.size = kwargs.get("size", 1)
        self.kinds = [type(v).__name__ for v in kwargs.values()]


def stores(**kw):
    kw["late"] = "text"
    kw.setdefault("more", 2.5)
    return kw.get("late", 0), kw.get("more"), kw.get("given", None), kw.pop("given", "gone")


def leaves(**kw):
    print(sorted(kw.items()))
    return kw.get("a")


def positional(a, /, b=0, **kw):
    return a, b, kw.get("a", "none")


class Spline:
    def __init__(self, points):
        self.points = points

    def __call__(self, u, scale=1):
        if u < 0:
            return self.points[0]
        return u * scale + self.points[-1]


class Shown:
    def __call__(self, x):
        return "<" + str(x) + ">"


def three(a, b, c=None):
    return [a, b, c]


def pair(n):
    if n > 1:
        return (n, "two", 2.0)
    return (n, "one")


def never(x=0, y=None):
    return x / 2 + (0 if y is None else y)


def main():
    for s in (Surface(base=(1, 0.5, 0)), Surface(spec=1), Checker(size=2, name="c"), Checker()):
        print(s.base, s.spec, s.rest, s.name)
    print(Checker(size=2.5, base=(0, 0, 0)).kinds)
    print(stores(given=1), stores())
    print(leaves(a=1, b="x"), leaves(b=2))
    print(positional(1, a="kw"), positional(2, 3))
    s = Spline([1, 2.5])
    print(s(0.5), s(1), s(-1), s(2, scale=3), [f(3) for f in (s, Shown())])
    print(list(map(Shown(), [1, None])), sorted([3, 1, 2], key=Spline([0])))
    print(three(*pair(1)), three(*pair(2)), three(*(1, 2)), three(*[4, 5, 6]))
    print(never(1.5), never(2.5, 1.0))


main()
