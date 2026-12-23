# SPDX-License-Identifier: MIT
# snakehead: dynamic
# What shlex and fnmatch asked for: fields set in branches of __init__, methods called on a type,
# str.maketrans, and dynamic values given to a typed standard module's Iterable parameters.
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


fields()
tables("abc", "xyz")
iterables(["a", 2], {"k": 1, 5: 2})
