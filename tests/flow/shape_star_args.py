# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def f(a, b):
    return a + b
def g(*args, **kw):
    return f(*args, **kw)
print(f(1, 2), f(*[3, 4]), f(*("a", "b")), f(**{"a": 1.5, "b": 2}), g(1, b=2), g("x", "y"), g(a=[1], b=[2]))
def h(a, *rest, k=0, **more):
    return (a, rest, k, sorted(more.items()))
print(h(1), h(1, 2, "3"), h("a", k="k"), h(1, z=2.5, k=None), h(*range(3), **{"q": 1}))
