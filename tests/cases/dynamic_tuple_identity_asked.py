# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""`is` between tuples that dynamic code holds: each stays the one object that it is."""
import json


def pair(n):
    return (n, str(n))


def same(a, b):
    return a is b


held = json.loads("{}")
p = pair(3)
held["p"] = p
held["q"] = p
print(held["p"] is held["q"], same(held["p"], p), same(p, pair(3)), held["p"] is p)
items = [p, pair(4)]
held["r"] = items[0]
print(held["r"] is p, [i for i, t in enumerate(items) if t is held["p"]])
print(id(held["q"]) == id(p))
