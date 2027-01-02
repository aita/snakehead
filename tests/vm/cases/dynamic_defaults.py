# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code: defaults made when the def runs, built-in functions as values, methods that take other
# parameters than those they override, super() with *args and **kwargs, a field set again below.
S = object()
n = 3


def shared(x=[]):
    x.append(1)
    return x


def computed(x=n * 2, *, k=max(1, n), f=len):
    """Its docstring."""
    return x, k, f("abc")


def marked(x=S):
    return x is S


n = 10


class A:
    limit = [5]

    def __init__(self, x, y=2):
        self.x = x
        self.y = y

    def m(self, a, b=1):
        return a + b + self.x

    def twice(self, a):
        return self.m(a) * 2

    def items(self, seen={}):
        seen[len(seen)] = self.x
        return seen


class B(A):
    def __init__(self, *args, **kw):
        super().__init__(*args, **kw)
        self.z = 1

    def m(self, *a, **k):
        return super().m(*a, **k) + 100


class C(A):
    def __init__(self, x):
        self.x = x   # and no y

    def m(self, a, b=5, c=7):
        return (a, b, c)


class D(B):
    def m(self, a):
        return super().m(a, b=a) + 1000


def outer(k):
    def inner(x=k + 1):
        return x
    return inner


def attempt(f):
    try:
        print(f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def main():
    print(shared(), shared(), shared([0]), shared())
    print(computed(), computed(1, k=2, f=sum) if False else computed(1, k=2), marked(), marked(None))
    b = B(1, y=5)
    print(b.x, b.y, b.z, b.m(1), b.m(1, b=2), b.twice(1), A(1).twice(1))
    c = C(4)
    print(c.x, c.m(1), c.m(1, 2, 3), c.twice(1), D(1).m(2), D(1).twice(2))
    attempt(lambda: c.y)
    attempt(lambda: B())
    attempt(lambda: B(1, 2, 3))
    attempt(lambda: B(1, q=3))
    attempt(lambda: B(1, x=3))
    attempt(lambda: b.m())
    print(A(1).items(), A(2).items(), A(3).items({}))
    f = max
    print(f(1, 2), f([3, 1], key=lambda v: -v), f is max, f, [g([2, 1]) for g in [min, max, sum, len, sorted, list]])
    print(sorted(["bb", "a"], key=len), list(map(abs, [-1, 2])), list(map(pow, [2, 3], [3, 2])), {"r": round}["r"](2.567, 1))
    p = print
    p("a", 1, sep="-", end="!\n")
    print(outer(1)(), outer(5)(), outer(5)(0))
    rows = [(i, str(i)) for i in range(3)]
    rows[0] = None
    rows.append("end")
    print(rows)


main()
