# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""pickle: what a key reaches, lists in named tuples, values before their attributes, attributes over a class's (tests/pickle_test.py:
reached.txt has Snakehead's lines)."""
import datetime
import pickle
from pickle import loads as undo

import kept


class D:
    kind = "d"

    def __init__(self):
        self.n = 1

    def say(self):
        return self.kind

    @property
    def twice(self):
        return 2 * self.n

    @property
    def half(self):
        return self.n // 2

    @half.setter
    def half(self, value):
        self.n = self.n + 2 * value


class Index:
    def __init__(self):
        self.n = 1

    def __index__(self):
        return self.n

    def __iter__(self):
        return iter([self.n])


class J:
    """Its hash reads the objects in its dict"""

    def __init__(self, n):
        self.n = n
        self.d = {}

    def __hash__(self):
        return 7 + sum([len(x.name.s) for x in self.d.values() if isinstance(x, kept.R)])

    def __eq__(self, other):
        return isinstance(other, J) and self.n == other.n


class Given:
    def __init__(self, a, b=3):
        self.a = a
        self.b = b


def attempt(what, f):
    try:
        print(what, "gives", f())
    except Exception as e:
        print(what, "raises", type(e).__name__, e)


def word(s):
    return b"\x8c" + bytes([len(s)]) + s


def obj(module, cls):
    return b"c" + module + b"\n" + cls + b"\n)\x81"


def growing(second):
    """A key found good whose list takes in an unfinished object afterwards; then it, or another key, is used again"""
    r = kept.R()
    k = kept.K()
    other = kept.K()
    items = [None, r]
    r.a = k.items = items
    items[0] = {k: 1}
    r.b = {(other if second else k): 2}
    return pickle.dumps(r)


def together():
    """Two keys and their values in one SETITEMS: the first key reaches the dict they go into, where the first value is not finished"""
    r = kept.R()
    k = J(1)
    other = J(2)
    d = {k: r, other: 1}
    k.d = other.d = d
    r.a = d
    return pickle.dumps(r)


def table():
    """What the engines cannot share they refuse, each in its words"""
    t = kept.Table()
    t.fill()
    data = pickle.dumps(t)
    try:
        return pickle.loads(data).tell() == "2 2"
    except (pickle.UnpicklingError, TypeError):
        return True


def over(value):
    d = D()
    d.kind = value
    return pickle.loads(pickle.dumps(d)).say()


def hidden():
    d = D()
    d.say = 5
    return len(pickle.dumps(d))


def main():
    attempt("the same key again", lambda: type(pickle.loads(growing(False))).__name__)
    attempt("another key", lambda: type(pickle.loads(growing(True))).__name__)
    attempt("two keys at once", lambda: type(pickle.loads(together())).__name__)
    team = obj(b"kept", b"Team") + b"q\x00}" + word(b"members") + b"]q\x01sb"
    member = obj(b"kept", b"K") + b"q\x02}" + word(b"items") + b"h\x00sb"
    attempt("a list that a field has a copy of", lambda: pickle.loads(b"]" + team + b"a" + b"}" + member + b"K\x01sa" + b"h\x01" + obj(b"kept", b"R") + b"a0" + b"}h\x02K\x01sa."))
    attempt("a table that its nodes have", table)
    attempt("a parameter's default", lambda: hasattr(Given, "b"))
    attempt("a state without it", lambda: vars(undo(obj(b"__main__", b"Given") + b"}" + word(b"a") + b"K\x01sb.")))
    attempt("without the one that may lack", lambda: vars(undo(pickle.dumps(kept.Late("n")))).keys())
    attempt("with that one alone", lambda: undo(obj(b"kept", b"Late") + b"}" + word(b"late") + b"K\x01sb.").tell())
    k = obj(b"kept", b"K") + b"q\x00}" + word(b"items") + b"Nsb"
    attempt("a second state", lambda: pickle.loads(b"]" + b"}" + k + b"K\x01sa" + b"h\x00}" + word(b"items") + b"]" + obj(b"kept", b"R") + b"asb0."))
    xs = [1]
    attempt("a list in a field and a named tuple", lambda: pickle.loads(pickle.dumps(kept.Hold(xs, xs))).tell())
    attempt("two lists", lambda: pickle.loads(pickle.dumps(kept.Hold([1], [1]))).tell())
    row = kept.Row(xs, 1)
    attempt("a named tuple twice", lambda: [r is not None for r in pickle.loads(pickle.dumps([row, row]))])
    attempt("over a class attribute", lambda: over("mine"))
    attempt("over a method", hidden)
    attempt("a method in the stream", lambda: pickle.loads(obj(b"__main__", b"D") + b"}(" + word(b"n") + b"K\x01" + word(b"twice") + b"K\x01ub."))
    attempt("a property's setter", lambda: pickle.loads(obj(b"__main__", b"D") + b"}(" + word(b"half") + b"K\x01" + word(b"n") + b"K\x01ub."))
    attempt("a date", lambda: pickle.loads(pickle.dumps(datetime.date(2024, 2, 3))))
    attempt("an unused class", lambda: undo(obj(b"kept", b"Dead") + b"}" + word(b"q") + b"K\x07sb.").q)
    attempt("a date of nothing", lambda: undo(b"cdatetime\ndate\n)\x81."))
    attempt("a date of three ints", lambda: undo(b"cdatetime\ndate\nM\xe8\x07K\x02K\x03\x87\x81."))
    vec = b"ckept\nVec\n)\x81"
    done = b"}(" + word(b"x") + b"G?\xf0\0\0\0\0\0\0" + word(b"y") + b"G@\0\0\0\0\0\0\0ub"
    attempt("a value and its attributes", lambda: undo(obj(b"kept", b"Place") + b"}" + word(b"at") + vec + done + b"sb.").tell())
    attempt("a value before its attributes", lambda: undo(obj(b"kept", b"Place") + b"}" + word(b"at") + vec + b"sb.").tell())
    attempt("an abstract base", lambda: undo(pickle.dumps(kept.Square(3))).area())
    # an object that is not finished where the runtime would ask for its __index__() or __iter__()
    part = obj(b"__main__", b"Index")
    attempt("an index", lambda: undo(b"](K\x01e" + part + b"K\x02s."))
    attempt("a byte", lambda: undo(b"\x96\0\0\0\0\0\0\0\0" + part + b"a."))
    attempt("bytes of a list", lambda: undo(b"cbuiltins\nbytes\n](" + part + b"e\x85R."))
    attempt("a range", lambda: undo(b"cbuiltins\nrange\n" + part + b"\x85R."))
    attempt("a dict of pairs", lambda: undo(b"cbuiltins\ndict\n](" + part + b"e\x85R."))
    attempt("a set by NEWOBJ", lambda: undo(b"cbuiltins\nset\n](" + obj(b"kept", b"R") + b"e\x85\x81."))


main()
