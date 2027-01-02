# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class below list or dict: what its own list takes, and what an __init__ that is called again, late or never leaves."""


class Row(list):
    pass


class Named(list):
    def __init__(self, name, items=()):
        self.name = name
        if items:
            super().__init__(items)


class Two:
    def __init__(self, n):
        self.n = n

    def __index__(self):
        return self.n


def tried(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return type(e).__name__, str(e)


r = Row()
print(r, len(r), Row((1, 2)), Row("ab"), Row({3: 4}), Row(x * x for x in range(4)), Row(range(3)), Row(Row([5])))
r.extend((1, 2))
r.extend("xy")
r.extend(x for x in (7, 8))
r += {9: 0}
r += range(2)
r.append(r)
print(len(r), r[7], r[-1] is r)
r.pop()
print(r.pop(Two(1)), r.pop(True), r.pop(-1), r)
r.insert(Two(1), "in")
r.insert(True, "one")
r.insert(-100, "first")
print(r, r[Two(2)], r[True], r.index(7), r.index(7, 2, 99), r.count("x"))
for bad in (lambda: r.pop("a"), lambda: r.pop(99), lambda: r.insert(None, 1), lambda: r.extend(5), lambda: Row(5), lambda: r["a"],
            lambda: r.index(1000), lambda: r.remove(1000), lambda: Row().pop()):
    print(tried(bad))
m = Row([3, 1, 2])
kept = m
m *= 2
print(m is kept, m, m * 0, 2 * Row([1]))
m *= -1
print(m, m is kept)
m.extend([3, 1, 2])
m.sort()
print(m)
m.sort(key=lambda x: -x, reverse=True)
print(m)
print(tried(lambda: Row([1, "a"]).sort()))
m.__init__([9])
print(m)
m.__init__()
print(m, m == [], bool(m))
m.__init__(m)
print(m)
print(Named("n"), Named("n").name, Named("n", [1, 2]), len(Named("e", "")))
again = Named("n", [1])
again.append(2)
print(again, again + [3], [0] + again, again == [1, 2], again < [2])
again.extend(again)
print(again)
again += again
print(len(again), list(reversed(again))[:2], sum(again), 2 in again)


class Bag(dict):
    pass


class Counts(dict):
    def __init__(self, start):
        self.start = start

    def __missing__(self, key):
        return self.start


b = Bag(a=1)
b.__init__({"b": 2}, c=3)
print(b, len(b), b.get("a"), sorted(b))
c = Counts(4)
c["x"] = c["x"] + 1
print(c, c["y"], c.start, "y" in c)


class Kept(list):
    def __init__(self, *a):
        self.tag = "t"
        if a:
            super().__init__(a[0])


class KeptDict(dict):
    def __init__(self, *a, **k):
        super().__init__(*a, **k)
        self.z = "z"


# __init__ called again keeps what the object holds, but where it calls the base's
again = Kept([1, 2, 3])
again.__init__([9])
print(again, len(again))
again.__init__()
print(again)
kept = KeptDict([("k", 1)], y=2)
kept.__init__(w=3)
print(kept, sorted(kept))
