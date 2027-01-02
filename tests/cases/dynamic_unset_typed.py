# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Locals without a hint that may be read before they are assigned: each keeps its type, and the read is the UnboundLocalError.


def loop(n):
    for i in range(n):
        v = i * 2
    return v


def walrus(xs):
    for x in xs:
        if (y := x + 1) > 3:
            z = str(y)
    print(y)
    return z


def closed(n):
    if n:
        k = 3.5
    def g():
        return k
    try:
        print(g())
    except NameError as e:
        print(type(e).__name__, e)
    return g


def with_(b):
    import io
    if b:
        with io.StringIO() as f:
            w = 3
    else:
        try:
            raise ValueError("x")
        except ValueError as err:
            m = str(err)
    try:
        print(w)
    except UnboundLocalError as e:
        print(e)
    try:
        print(m)
    except UnboundLocalError as e:
        print(e)


def aug(n):
    if n > 1:
        t = 1
    t += 1
    return t


def many(n):
    for a, (b, *c) in [(1, ("x", 2, 3.0))] * n:
        pass
    return a, b, c


def gen(n):
    if n:
        q = 1
    yield 0
    yield q


def wh(n):
    while n:
        r = n
        n -= 1
    else:
        s = "e"
    return s, r


for f, args in [(loop, (3, 0)), (walrus, ([1, 5], [1], [])), (closed, (1, 0)), (with_, (True, False)), (aug, (2, 0)), (many, (1, 0)), (gen, (1, 0)), (wh, (2, 0))]:
    for a in args:
        try:
            r = f(a)
            print(list(r) if f is gen else r if f is not closed else "g")
        except NameError as e:
            print(type(e).__name__, e)
print(loop(4) + 1, aug(5) + 1)
