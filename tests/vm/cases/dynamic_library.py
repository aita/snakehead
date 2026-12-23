# SPDX-License-Identifier: MIT
# snakehead: dynamic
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
