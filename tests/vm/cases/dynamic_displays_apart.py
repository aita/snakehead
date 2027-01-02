# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Expressions with no name to blame are made of Anys where they stand, and the other names keep their types."""


def twice(n):
    return n * 2


def tried(f, *a):
    try:
        print(f(*a))
    except Exception as e:
        print(type(e).__name__, e)


# a loop over a tuple whose items have no one type: each the object it is
xs = [1, 2]
d = {"k": 1}
for x in (xs, d, {"new": 3}, (4, 5), None, twice(3)):
    if isinstance(x, list):
        x.append(9)
    if isinstance(x, dict):
        x["more"] = len(x)
    print(x, x is xs, x is d)
print(xs, d)
for bad in ({"x": 1},):
    bad["y"] = 2
    print(bad)

# displays and empty containers inside an expression
tried(lambda k: {"a": 1}[k], "a")
tried(lambda k: {"a": 1}[k], 5)
tried(lambda k: {1: "one", 2: "two"}[k], True)
print(set() == set(), dict(), len(dict()), set(), frozenset())
c = {1: 2}
print([c.keys()] == [{1: 3}.keys()], [c.items()] == [{1: 3}.items()])

# one object for two targets of Anys
e = {}
e["a"] = e["b"] = [1, 2.5]
e["a"].append("x")
print(e, e["a"] is e["b"])
e["a"] = e["b"] = (1, 2.5)
print(e["a"] is e["b"], twice(4))


# a comprehension under a written hint takes an Any as the hint's type
def lengths(rows) -> dict[str, int]:
    return {k: len(v) for k, v in rows.items()}


def wrong(rows) -> list[int]:
    return [k for k in rows]


print(lengths({"a": [1, 2], "b": []}), lengths({"c": "xyz"}))
tried(lambda rows: wrong(rows), [1, 2])


# the tuple of a method's `*args` is one object
class Kept:
    def __call__(self, *args):
        self.args = args
        return self.args is args


kept = Kept()
print(kept(1, "a"), kept.args, kept(), kept.args)
