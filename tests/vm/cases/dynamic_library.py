# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What shlex and copy asked for: fields set in branches of __init__, methods called on a type,
# str.maketrans, dynamic values given to a typed standard module's Iterable parameters, and
# __eq__ and __repr__ that raise, called by comparisons and containers.
import itertools


class Reader:
    def __init__(self, mode):
        self.mode = mode
        if mode:
            self.eof = None
        else:
            self.eof = ""
        if mode == 2:
            self.only = 5

    def more(self, v):
        self.later = v
        self.mode = v


def fields():
    for mode in [0, 1, 2]:
        r = Reader(mode)
        print(r.eof, hasattr(r, "only"), getattr(r, "only", "none"), hasattr(r, "later"))
        r.more(7)
        print(r.later, r.mode)
        try:
            print(r.only)
        except AttributeError as e:
            print(e)


def tables(x, y):
    print(dict.fromkeys(x), dict.fromkeys(x, 0), str.maketrans(x, y), "".maketrans(x, y, "zé"))
    print("a-b".translate(str.maketrans({"a": "XX", 45: None, "b": 99})), str.upper(x), "abc".translate(str.maketrans(x, y)))
    for a in ([1], [None], [{1.5: 2}], [{"ab": 1}], ["a", "bc"], [1, "b"], ["a", 2], []):
        try:
            print(str.maketrans(*a))
        except (TypeError, ValueError) as e:
            print(type(e).__name__, e)
    t = str
    print(t.join("-", ["a", "b"]))
    try:
        print(t.nothing(1))
    except AttributeError as e:
        print(e)


def iterables(xs, d):
    print(list(itertools.product(xs, (False, True))))
    print(list(itertools.chain(xs, d, "ab", [1.5], xs)))
    print(list(itertools.islice(xs, 1)), list(itertools.pairwise(d)))
    print(list(itertools.zip_longest(xs, [1, 2, 3], fillvalue=None)))


class Bad(Exception):
    pass

class C:
    def __init__(self, x):
        self.x = x
    def __eq__(self, other):
        if other.x == 9:
            raise Bad("nine")
        return self.x == other.x
    def __hash__(self):
        return 1
    def __repr__(self):
        if self.x == 8:
            raise Bad("eight")
        return "C(%s)" % self.x


def t(f):
    try:
        print(f())
    except Bad as e:
        print("Bad", e)
    except AttributeError as e:
        print(e)


def raising():
    a, b, n, e = C(1), C(1), C(9), C(8)
    t(lambda: a == b)
    t(lambda: a == n)
    t(lambda: a == 3)
    t(lambda: [a, n] == [b, b])
    t(lambda: [b, b] == [a, n])
    t(lambda: [a, b].index(n))
    t(lambda: n in [a, b])
    t(lambda: {a: 1}[n])
    t(lambda: {a: 1, n: 2})
    t(lambda: {1: a} == {1: n})
    t(lambda: (a, e))
    t(lambda: repr({1: e}))
    t(lambda: a.__class__.__name__)


fields()
tables("abc", "xyz")
iterables(["a", 2], {"k": 1, 5: 2})
raising()


# (what difflib asked for)
def pair(a, b=2):
    yield a
    yield b


class Triple:
    def __init__(self, *xs):
        self.xs = xs

    def __iter__(self):
        return iter(self.xs)

    def __getitem__(self, i):
        return self.xs[i]


def optional(a: int = 1, b: int | None = None, c: str | None = "x"):
    return a, b, c


def typed() -> list[tuple[str, int]]:
    return [("a", 1), ("b", 2)]


def formats(d, x):
    print("%(a)s-%(b)5.1f%% %(a)r %(c d)s" % d, "%(k)03d" % dict(k=7), "%s" % d)
    for bad in ("%(zz)s", "%(a", "%(a)s %(a)d"):
        try:
            print(bad % d)
        except (KeyError, ValueError, TypeError) as e:
            print(type(e).__name__, e)
    try:
        print("%(a)s" % x)
    except TypeError as e:
        print(e)


def more(i, j, step):
    g = pair
    print(list(g(*[1])), list(pair(*[1, 3])), list(g(5, b=6)))
    print(optional(*[4]), optional(**{"b": 5}))
    x = y = {}
    x["k"] = 1
    print(x is y, y, typed(), typed()[0])
    t = Triple(1, 2, 3)
    a, b, c = t
    print(a + b + c, t[1], Triple(4, 5)[-1])
    try:
        a, b = t
    except ValueError as e:
        print(e)
    for tag, _, _, k in [("x", 1, 2, 3), ("y", 4, 5, 6)]:
        print(tag, _, k)
    print([k for k in range(i, j)], list(range(j, i, step)), [k for k in range(j, i, step)])
    s: str = "abcdef"
    print(s[i:j], s[::step], (10, 20, 30)[i], (10, 20, 30)[i:])


formats({"a": "A", "b": 2.55, "c d": [1]}, 3)
more(1, 5, -2)
