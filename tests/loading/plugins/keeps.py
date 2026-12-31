# SPDX-License-Identifier: MIT
"""What ../keeps_app.py gives a loaded module, and takes of it."""
K = None
LAST = None


def fill(b):
    global K
    K = b.d
    b.d["m"] = len(b.d)
    b.by[50] = ["made", "here"]
    b.a["any"] = [1, {"x": 2}]
    b.free["free"] = b
    b.s.add(1)
    b.t[(7, 8)] = "module"
    b.f["one"] = 1.0
    b.n["native"] = {"q": 7}


def text(b):
    print(sorted(b.fz), type(b.fz).__name__, type(b.s).__name__, 4 in b.fz, len(b.fz), b.fz | {9} == {3, 4, 9})
    return f"{b.d} {b.by} {b.a} {sorted(map(str, b.free))} {sorted(b.s)} {b.t} {b.f} {b.n}"


def totals(f):
    mine = {"p": 5}
    r = f(mine)
    mine["after"] = 1
    r2 = f(mine)
    return r, r2, mine, len(mine), "total" in mine, mine is mine


def shows(f):
    mine = {"p": 5}
    return f(mine), mine


def gen(n):
    for i in range(n):
        yield i


def same(d):
    return d is K


def walk(d, a):
    out = []
    for k, v in d.items():
        out.append((k, v))
    for k in a:
        out.append(k)
    out.append(sum(d.values()))
    out.append({**d, "more": 1})
    out.append([k for k in reversed(d)])
    out.append(d.pop("none", None))
    try:
        for k in d:
            d["grown"] = 1
    except RuntimeError as e:
        out.append(str(e))
    d.setdefault("set", 4)
    e = dict(d)
    d.clear()
    d.update(e)
    return out, d


def grow(xs):
    xs.append("n")
    return xs[0]


def put(d, k, v):
    d[k] = v
    return len(d)


def keep(xs):
    global LAST
    LAST = xs


def kept():
    return LAST


def a_class(ret, S):
    for x in (b"", b"abc", bytearray(b"q"), "", "a", (), 10**30, 0.5, None):
        print(repr(x), ret(x) is x)
    print(S.st(1), S.cl(2), S.me(S()))
    for what in ("kinds", "n", "st", "__name__", "__module__"):
        try:
            v = getattr(S, what)
            print(what, v if what != "st" else callable(v))
        except AttributeError as e:
            print(e)
    try:
        S.kinds.append("x")
        S.n = 7
        print(hasattr(S, "kinds"), S().n, S().kinds)
    except AttributeError as e:
        print(e)

