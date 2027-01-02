# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists of python mode given to typed code: the same list for both, which takes other values again when no typed code holds it
(docs/design/list-item-types.md)."""

import json

import lib


def tried(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return type(e).__name__


def refused(xs, x):
    """x goes into xs under CPython alone"""
    try:
        xs.append(x)
    except TypeError:
        return "refused"
    xs.pop()
    return "refused"


def kept():
    xs = json.loads("[1, 2]")
    s = lib.Stack(xs)
    xs.append(3)
    s.push(4)
    print(xs, s.items, xs is s.items, xs == s.items, len(xs), xs[0], xs[-1])
    print("kept", refused(xs, "a"), xs, s.items)
    print([x for x in xs], 3 in xs, xs.index(4), sorted(xs, reverse=True), xs + [5], xs * 2, xs[1:3])
    xs[0] = 7
    del xs[1]
    xs += [8, 9]
    xs.insert(0, 0)
    print(xs.pop(), xs, s.items)
    xs.reverse()
    xs.sort(key=lambda v: -v)
    print(xs, s.items, str(xs), repr(s.items))
    for x in xs:
        if x == 7:
            xs.append(1)
    print(xs, s.items)
    ys = []
    s = lib.Stack(ys)
    s.push(1)
    print(ys, s.items)


def soft():
    xs = [3, 1]
    xs.append(2)
    lib.sort_it(xs)
    print(xs)
    xs.append("a")
    print(xs)
    print(lib.log(xs), xs)
    xs.pop()
    xs = list(xs)  # (one that held a str is no list[int] any more: kinds.py)
    lib.add(xs, 5)
    lib.add(xs, 6)
    print(xs, lib.total(xs))
    xs[0] = None
    print(xs, type(xs).__name__, xs == [None, 2, 3, 5, 6])


def during():
    xs = [1, 2, 3]
    print(lib.each(xs, lambda v: xs.append(v) if len(xs) < 5 else None), xs)
    print("during", lib.each(xs, lambda v: refused(xs, "a")), xs)
    xs.append("b")
    print(xs)
    xs = [1]
    print(lib.change_and_call(xs, lambda: xs.append(5)), xs)
    xs.append("c")
    print(xs)


def walk():
    xs = [1, 2, 3]
    out = []
    for x in xs:
        out.append(x)
        if x == 2:
            s = lib.Stack(xs)
            s.push(4)
            xs.append(5)
    print(out, xs)
    it = iter(xs)
    print(next(it), lib.total(xs), list(it))


def kinds():
    fs = [1.5, 2.5]
    f = lib.Floats(fs)
    fs.append(3.5)
    print(f.items, fs)
    ts = "b a".split()
    t = lib.Strs(ts)
    ts.append("c")
    ts.sort()
    print(t.items, ts, ",".join(ts))
    bs = [True, False]
    b = lib.Bools(bs)
    bs.append(True)
    print(b.items, bs)
    ns = [lib.Node(1), lib.Node(2)]
    n = lib.Nodes(ns)
    ns.append(lib.Node(3))
    print([x.n for x in n.items], ns[0] is n.items[0])
    print("nodes", refused(ns, json.loads("1")))


def anys():
    xs = [1, 2]
    print(lib.log(xs), lib.total(xs))
    k = lib.KeepAny(xs)
    s = lib.Stack(xs)
    lib.add(xs, 9)
    print(k.text(), xs, s.items)
    ys = [1]
    k = lib.KeepAny(ys)
    lib.add(ys, 2)
    k.put("a")
    print(k.text(), ys)


def put(r, xs):
    r.xs = xs


# a setter and a method of two underscores have the list until they return
def setters():
    r = [lib.Row(), json.loads("1")][0]
    for f in [put, lambda r, xs: setattr(r, "xs", xs), lambda r, xs: r.__setitem__(7, xs)]:
        xs = json.loads("[1, 2]")
        f(r, xs)
        print(r.xs, xs)
        xs.append("any")
        print(xs)


def main():
    for f in [kept, soft, during, walk, kinds, anys, setters]:
        f()
    xs = [1]
    print(lib.back(xs) is xs)


main()
