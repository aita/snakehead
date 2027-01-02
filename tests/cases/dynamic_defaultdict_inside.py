# snakehead: mode=python
"""A defaultdict whose factory sets the missing key itself: what it set stays, as in CPython 3.14; and the arguments of frozenset()."""
from collections import defaultdict

d = defaultdict()


def factory():
    d["k"] = "inside"
    return "result"


d.default_factory = factory
print(d["k"], dict(d), d["other"], dict(d), d["k"])
e = defaultdict(list)
e["a"].append(1)
print(e["a"], e["b"], dict(e))
for make in (frozenset, set):
    for args in ((), ([1],), ([1], [2])):
        try:
            print(make(*args))
        except TypeError as err:
            print(err)
try:
    print(frozenset([1], [2]))
except TypeError as err:
    print(err)
