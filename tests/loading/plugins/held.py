"""Containers that go to the program while an operation on them, or on what they hold, is under way (../holding.py): the
program gets the container, or the operation is refused and nothing of it is lost."""
import sides


class Key:
    def __init__(self, n, d):
        self.n, self.d = n, d

    def __hash__(self):
        if self.d is not None:
            sides.see(self.d)
        return 1

    def __eq__(self, o):
        if self.d is not None:
            sides.see(self.d)
        return self.n == o.n


class Index:
    def __init__(self, n, xs):
        self.n, self.xs = n, xs

    def __index__(self):
        sides.see(self.xs)
        return self.n


class Shown:
    def __init__(self, xs):
        self.xs = xs

    def __repr__(self):
        sides.see(self.xs)
        return "S"


def attempt(what, xs, f, want):
    """f() changes xs into `want`, or is refused and leaves what it was (an extend(): as far as it came)."""
    before = [x for x in xs]
    try:
        f()
        ok = [x for x in xs] == want
    except TypeError as e:
        now = [x for x in xs]
        ok = "cannot go from a loaded module" in str(e) and now == before[:len(now)] + want[len(before):len(now)] and len(now) >= len(before)
    if not ok:
        print(what, before, xs, want)
    sides.see(xs)
    print(what, ok, len(xs) == sides.size(xs))


def passing(xs, values):
    for v in values:
        sides.see(xs)
        yield v


def assign(xs, i, v):
    xs[i] = v


def cut(xs, a, b, v):
    xs[a:b] = v


def remove(xs, i):
    del xs[i]


def lists():
    a = [3, 1, 2]
    attempt("sort", a, lambda: a.sort(key=lambda v: sides.see(a) or v), [1, 2, 3])
    b = [1, 2]
    attempt("extend", b, lambda: b.extend(passing(b, [3, 4])), [1, 2, 3, 4])
    c = [1, 2, 3]
    attempt("setitem", c, lambda: assign(c, Index(1, c), 9), [1, 9, 3])
    d = [1, 2, 3]
    attempt("setslice", d, lambda: cut(d, Index(0, d), Index(2, d), passing(d, [7, 8, 9])), [7, 8, 9, 3])
    e = [1, 2, 3]
    attempt("delitem", e, lambda: remove(e, Index(1, e)), [1, 3])
    f = [1, 2]
    attempt("insert", f, lambda: f.insert(Index(0, f), 5), [5, 1, 2])
    g = [1, 2, 3]
    attempt("getitem", g, lambda: g[Index(1, g)] == 2 or print("wrong"), [1, 2, 3])
    h = [[1], [2, 3]]
    attempt("inner", h, lambda: h[1].sort(key=lambda v: sides.see(h) or -v), [[1], [3, 2]])
    i = [1]
    i.append(Shown(i))
    try:
        print(str(i) == "[1, S]")
    except TypeError as x:
        print("cannot go from a loaded module" in str(x))
    print(len(i), sides.size(i))


def tables():
    for op in ["get", "set", "del", "in", "pop", "setdefault", "update"]:
        off = None
        d = {}
        for n in (1, 2):
            d[Key(n, off)] = n
        for k in d:
            k.d = d
        k = Key(2, d)
        size = len(d)
        try:
            if op == "get":
                ok = d.get(k) == 2
            elif op == "set":
                d[k] = 5
                ok = True
            elif op == "del":
                del d[k]
                ok = len(d) == 1
            elif op == "in":
                ok = k in d
            elif op == "pop":
                ok = d.pop(k) == 2
            elif op == "setdefault":
                ok = d.setdefault(k, 7) == 2
            else:
                d.update({Key(3, off): 3})
                ok = len(d) == 3
        except TypeError as e:
            ok = "cannot go from a loaded module" in str(e) and len(d) == size
        for x in d:
            x.d = off
        print(op, ok, sorted([x.n for x in d])[0], len(d) == sides.size(d))
    s = set()
    for n in (1, 2):
        s.add(Key(n, off))
    k = Key(3, s)
    try:
        s.add(k)
        ok = len(s) == 3
    except TypeError as e:
        ok = len(s) == 2
    k.d = off
    print("add", ok, len(s) == sides.size(s))
    t = {1, 2}
    try:
        t.update(passing(t, [3, 4]))
        ok = t == {1, 2, 3, 4}
    except TypeError as e:
        ok = t == {1, 2}
    print("set update", ok, len(t) == sides.size(t))


def loops():
    xs = [1, 2, 3, 4]
    print([(sides.see(xs), x, len(xs)) for x in xs])
    d = {1: "a", "k": "b", 2.5: "c"}
    print([(sides.see(d), k, v, len(d)) for k, v in d.items()])
    s = {1, 2, 3}
    print([(sides.see(s), x, len(s)) for x in s])
    zs = [1, 2, 3]
    print(list(zip(zs, map(lambda x: sides.see(zs) or x, zs))), list(reversed(zs)))
    e = enumerate(zs)
    next(e)
    sides.see(zs)
    print(list(e))
    m = [5, 6, 7]
    print(max(m, key=lambda x: sides.see(m) or x), min(m, key=lambda x: sides.see(m) or -x), sum(sides.see(m) or x for x in m))
    m[1:2] = [sides.see(m), 2]
    m += [9]
    m.extend(sides.see(m) or x for x in [1, 2])
    print(m, [0] + m, m * 2, m == list(m), m[1:4], 9 in m, m.index(9), m.count(2), m.pop(), len(m))
    a, *b = m
    print(a, b)


def main():
    lists()
    tables()
    loops()
