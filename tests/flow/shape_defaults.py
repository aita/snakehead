# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def acc(v, into=[]):
    into.append(v)
    return into
print(acc(1), acc("a"), acc(2.5), acc(None, []), len(acc([1])))
base = 10
def scaled(x, by=base):
    return x * by
base = "s"
print(scaled(2), scaled(2, "ab"), scaled("x", 3), scaled(1.5))
def opt(a, b=None, c=0):
    if b is None:
        b = a
    return a + b + c
print(opt(1), opt(1, 2), opt(1.5, c=1), opt("a", "b", "c"), opt([1], c=[2]))
