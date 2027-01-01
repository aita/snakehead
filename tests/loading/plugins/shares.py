# SPDX-License-Identifier: MIT
"""Lists that this module and the program both hold and change (../shares_app.py): there is one, as in CPython."""
import shares_api as api

keep = [None]
seen = [None]
held = []


def see(x):
    seen[0] = x


def last():
    return seen[0]


def app(xs, v):
    xs.append(v)


def put_inner(n):
    n.append(["m"])
    n[0].append("m0")
    n[-1].append("m1")
    keep[0] = n[-1]


def put_kept(n):
    k = ["k"]
    n.append(k)
    keep[0] = k
    k.append("k2")


def kept():
    return keep[0]


def kept_append(v):
    keep[0].append(v)


def set_xs(b):
    k = [1]
    keep[0] = k
    b.xs = k
    k.append(2)


def make():
    k = [7]
    keep[0] = k
    return k


def call(f):
    k = [8]
    keep[0] = k
    f(k)
    k.append(9)


def fill(d):
    k = ["f"]
    d[0] = k
    keep[0] = k
    k.append("g")


def same(a, b):
    return a is b


def run():
    xs = [1, 2]
    r = api.keep(xs)
    xs.append(3)
    r.append(4)
    print("keep", xs, api.store.xs, r is xs, api.store.xs is xs, api.store.total())
    more = {"m": [1]}
    api.keep([0], more)
    more["m"].append(2)
    more["n"] = xs
    xs.append(5)
    print("more", more, api.store.by, api.store.by is more)
    row = ["r"]
    api.store.add(row).append("s")
    row.append("t")
    rows = [row, ["u"]]
    print("rows", api.store.rows)
    api.store.many(rows)
    rows.append(row)
    api.store.rows[1].append("v")
    row.append("w")
    print("rows", rows, api.store.rows is rows)
    api.table["x"] = row
    row.append("y")
    print("table", api.table)
    api.plain.append(2)
    p = api.plain
    p.append(3)
    print("plain", api.plain)
    ys = [7]
    api.plain = ys
    ys.append(8)
    print("plain", api.plain, api.plain is ys)
    api.Store.kinds = row
    row.append("z")
    api.Store.kinds.append("!")
    print("kinds", api.Store.kinds, api.store.kinds)
    api.Store.loose.append(ys)
    ys.append(9)
    print("loose", api.Store.loose)
    d = api.Data("d", ys)
    ys.append(10)
    d.xs.append(11)
    print("data", d.xs, ys, d.xs is ys, api.Data("e").xs)
    api.bare["q"] = ys
    ys.append(12)
    print("bare", api.bare)
    api.free.append(ys)
    api.free[0].append(5)
    ys.append(13)
    print("free", api.free)
    s = api.Store(ys)
    s.by["a"].append(3)
    s.by["b"] = ys
    ys.append(14)
    print("store", s.xs, s.by)
    g = api.later(ys)
    print(next(g), next(g), ys)
    ys.append(15)
    s2 = api.Store(xs=ys)
    s2.xs += [1]
    print(ys, s2.xs is ys)
    ys[0] = 70
    del ys[1]
    ys.sort()
    print(s2.xs, s.xs)
    api.show()
    ks = [5]
    api.known = ks
    ks.append(6)
    print("known", api.known, api.use(ks))
    ks.append(7)
    print(ks, api.known)


def hold(x):
    held.append(x)
    return x


def push(v):
    for h in held:
        h.append(v)


def drop():
    held.clear()


def fill_key(d, k):
    x = [k]
    d[k].extend(x)
    held.append(d[k])


def apply(f, *a):
    return f(*a)


def setp(o, xs):
    o.prop = xs
    held.append(xs)


def gen(xs):
    for x in xs:
        yield x
        x.append(1)


def first(p):
    p[0].append(77)
    return p[0]
