# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class P:
    def __init__(self, x):
        self.x = x
class Q:
    def __init__(self, x):
        self.x = x
        self.q = True
def getx(o):
    return o.x
def addx(a, b):
    return getx(a) + getx(b)
print(addx(P(1), P(2)), addx(P("a"), Q("b")), addx(Q(1.5), P(1)), addx(P([1]), P([2])), addx(Q(2 ** 63), Q(2 ** 63)), addx(P(True), Q(True)))
def apply(f, *a):
    return f(*a)
print(apply(getx, P(1)), apply(addx, P(1), Q(2)), apply(P, 5).x, apply(max, 1, 2.5), apply(len, "abc"), apply(str.upper, "s"), apply("x".join, ["a", "b"]), apply(lambda: None), apply(int, "7") + 1)
handlers = {"p": P, "q": Q, "len": len, "neg": lambda v: -v}
print(handlers["p"](1).x, handlers["q"]("s").q, handlers["len"]([1, 2]), handlers["neg"](2.5), handlers["neg"](True), [handlers[k](3) if k != "len" else handlers[k]("xyz") for k in sorted(handlers)][3].x)
