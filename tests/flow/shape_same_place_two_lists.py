# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def make():
    return []
def box(v):
    return [v]
def pair(a, b):
    return (a, b)
ints = make()
strs = make()
ints.append(1)
strs.append("a")
def head(xs):
    return xs[0] * 2
print(head(ints), head(strs), head(box(2.5)), head(box([1])), head(box(None) + [3]) if False else 0, pair(1, "a"), pair("a", 1)[0] * 2, pair(2.5, None))
def first(p):
    return p[0] + p[0]
print(first(pair(1, 2)), first(pair("x", 2)), first(pair([1], 0)), first(pair(1.5, 0)))
table = {}
def put(k, v):
    table.setdefault(k, make()).append(v)
put("a", 1)
put("a", "s")
put(1, 2.5)
put((1, 2), None)
print(table, [head(v) for k, v in table.items() if v[0] is not None])
