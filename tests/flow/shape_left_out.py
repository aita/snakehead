# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
_missing = object()
def f(a, b=None, c=_missing, *rest, d=0, **kw):
    out = [a]
    out.append("no b" if b is None else b)
    out.append("no c" if c is _missing else c)
    out.append(rest)
    out.append(d)
    return out
print(f(1), f(1, None), f(1, 2), f(1, 2, None), f(1, c=3), f(1, 2, 3, 4, 5), f("a", d=None))
class K:
    def m(self, x=None, y=()):
        return (x, y)
    def n(self, x=0):
        return x + 1
k = K()
print(k.m(), k.m(1), k.m(y=[1]), k.m(None, None), k.n(), k.n(2.5), k.n(x=True), K.m(k), K.n(k, 2 ** 64))
def g(x, flag=False):
    return x if flag else -x
print(g(1), g(1, True), g(2.5, 1), g(True), g(1, flag=None))
