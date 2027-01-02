# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code's operations that run methods of the program's, once for each such call, which raises: no exception is
lost and nothing runs after it. And a key whose __eq__ gives the dict it is looked up in to typed code, meanwhile."""

import givendicts_typed as t


class Stop(Exception):
    pass


class State:
    left = 0
    fired = 0


def tick():
    if State.fired > 0:
        print("a call after the exception")
    if State.left > 0:
        State.left -= 1
        if State.left == 0:
            State.fired += 1
            raise Stop


class Q:
    kind = "q"

    def __init__(self, n):
        self.n = n

    def __eq__(self, o):
        tick()
        return isinstance(o, Q) and o.n == self.n

    def __hash__(self):
        tick()
        return self.n % 2

    def __repr__(self):
        tick()
        return "Q(%d)" % self.n

    @property
    def twice(self):
        tick()
        return self.n * 2

    @twice.setter
    def twice(self, v):
        tick()
        self.n = v // 2


def stepped():
    x = yield 1
    tick()
    y = yield x
    tick()
    return y


def send(d):
    g = stepped()
    next(g)
    g.send(1)
    try:
        g.send(2)
    except StopIteration as e:
        return e.value


def clear_first(d):
    d.clear()
    d[Q(5)] = 1


def delete(d):
    del d[Q(1)]


def store(d):
    d[Q(3)] = 3
    d[Q(1)] = 0


def put_property(d):
    q = Q(1)
    q.twice = 8
    return q.twice


def walk(d):
    for k in d:
        if k == Q(2):
            return d[k]


def merge(d):
    d |= {Q(1): 5, Q(9): 6}
    return d


OPS = [
    ("get", lambda d: d.get(Q(3), 0)),
    ("item", lambda d: d[Q(2)]),
    ("in", lambda d: Q(4) in d),
    ("store", store),
    ("del", delete),
    ("pop", lambda d: d.pop(Q(1))),
    ("pop or", lambda d: d.pop(Q(7), None)),
    ("setdefault", lambda d: d.setdefault(Q(6), 1)),
    ("update", lambda d: d.update({Q(1): 4, Q(8): 1})),
    ("|=", merge),
    ("clear", clear_first),
    ("==", lambda d: d == {Q(1): 1, Q(2): 2, "s": 3}),
    ("repr", lambda d: repr(d)),
    ("copy", lambda d: len({**d, Q(2): 1})),
    ("walk", walk),
    ("list ==", lambda d: [Q(1), Q(2)] * 2 == [Q(1), Q(2), Q(1), Q(3)]),
    ("in list", lambda d: Q(9) in [Q(1)] * 3),
    ("property", put_property),
    ("send", send),
]


def main():
    for name, op in OPS:
        k = 1
        while True:
            State.fired = 0
            State.left = 0
            d = {Q(1): 1, Q(2): 2, "s": 3}
            State.left = k
            raised = False
            try:
                op(d)
            except Stop:
                raised = True
            State.left = 0
            if raised != (State.fired == 1):
                print("LOST", name, k)
            if State.fired == 0:
                break
            k += 1
        print(name, k)


class Giver:
    """A key equal to the str `s`, which gives the dict to typed code when it is compared."""

    def __init__(self, s, d):
        self.s = s
        self.d = d

    def __hash__(self):
        return hash(self.s)

    def __eq__(self, o):
        t.fill(self.d, "filled")
        return o == self.s


def given_meanwhile():
    for name, op in [
        ("get", lambda d, k: d.get(k)),
        ("in", lambda d, k: k in d),
        ("item", lambda d, k: d[k]),
        ("pop", lambda d, k: d.pop(k, "none")),
    ]:
        d = {"a": 1, "b": 2}
        try:
            print(name, op(d, Giver("b", d)), sorted(d))
        except (KeyError, TypeError) as e:
            print(name, type(e).__name__, sorted(d))


class Name:
    """An object that is, as a key, the str it holds."""

    def __init__(self, s):
        self.s = s

    def __hash__(self):
        return hash(self.s)

    def __eq__(self, o):
        return o == self.s


def equal_keys():
    d = {"a": 1, "b": 2, "c": 3}
    t.same(d)
    d[Name("a")] = 10
    print(d, d[Name("b")], Name("c") in d, Name("z") in d, d.get(Name("z"), 0), d.setdefault(Name("b"), 5))
    del d[Name("b")]
    print(d.pop(Name("c")), d.pop(Name("c"), 7), d)


main()
given_meanwhile()
equal_keys()
