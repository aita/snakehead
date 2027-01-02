# snakehead: mode=python
"""An Any as an index, a slice's bound, a byte stored or an operand: that operation alone converts it, or
raises CPython's error, and the container keeps its type."""
import json


class Ix:
    def __init__(self, v):
        self.v = v

    def __index__(self):
        print("index", self.v)
        return self.v


def show(f):
    try:
        print(repr(f()))
    except Exception as e:
        print(type(e).__name__, e)


class Buf:
    def __init__(self, n):
        self.b = bytearray(n)
        self.xs = [1, 2, 3, 4]
        self.t = "abcdef"
        self.raw = b"abcdef"

    def at(self, i):
        return self.b[i]

    def item(self, i):
        return self.xs[i]

    def ch(self, i):
        return self.t[i]

    def by(self, i):
        return self.raw[i]

    def put(self, i, v):
        self.b[i] = v
        return self.b

    def put1(self, v):
        self.b[1] = v
        return self.b

    def cut(self, lo, hi):
        return (self.b[lo:hi], self.xs[lo:hi], self.t[lo:hi], self.raw[lo:hi])

    def cut3(self, lo, hi, st):
        return (self.b[lo:hi:st], self.xs[lo:hi:st], self.t[lo:hi:st], self.raw[lo:hi:st])

    def fill(self, lo, hi, v):
        self.b[lo:hi] = v
        return self.b

    def add(self, i, v):
        self.b[i] += v
        return self.b

    def add1(self, v):
        self.b[1] += v
        return self.b

    def has(self, v):
        return (v in self.xs, v in self.t, v in self.raw)


d = json.loads('{"i": 1, "v": 7, "f": 1.5, "n": null, "t": true, "s": "a", "big": 1180591620717411303424, "m": -1, "o": 99, "x": 300}')
d["ix"] = Ix(2)
d["iy"] = Ix(5)
c = Buf(8)
for k in ("i", "f", "n", "t", "s", "big", "m", "o", "x", "ix"):
    print(k)
    show(lambda: c.at(d[k]))
    show(lambda: c.item(d[k]))
    show(lambda: c.ch(d[k]))
    show(lambda: c.by(d[k]))
    show(lambda: c.put(1, d[k]))
    show(lambda: c.put1(d[k]))
    show(lambda: c.put(d[k], 5))
    show(lambda: c.put(d[k], d["f"]))
    show(lambda: c.put(d[k], d["iy"]))
    show(lambda: c.cut(d[k], None))
    show(lambda: c.cut(1, d[k]))
    show(lambda: c.cut(d["iy"], d[k]))
    show(lambda: c.cut3(d[k], None, 2))
    show(lambda: c.cut3(None, None, d[k]))
    show(lambda: c.fill(1, 2, d[k] if k != "ix" else None))
    show(lambda: c.add(1, d[k]))
    show(lambda: c.add1(d[k]))
    show(lambda: c.add(d[k], 1))
    c = Buf(8)
show(lambda: c.fill(1, 2, [1, 2, 3]))
show(lambda: c.fill(1, 2, (4, 5)))
show(lambda: c.fill(1, 2, [1, 300]))
show(lambda: c.has(d["i"]))
show(lambda: c.has(d["s"]))
print(c.b, c.xs)
