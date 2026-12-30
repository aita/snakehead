# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class V:
    def __init__(self, n):
        self.n = n
    def __add__(self, o):
        if isinstance(o, V):
            return V(self.n + o.n)
        if isinstance(o, int):
            return V(self.n + o)
        return NotImplemented
    def __radd__(self, o):
        return V(o + self.n) if isinstance(o, (int, float)) else NotImplemented
    def __mul__(self, o):
        return NotImplemented
    def __eq__(self, o):
        return self.n == o.n if isinstance(o, V) else NotImplemented
    def __lt__(self, o):
        return self.n < (o.n if isinstance(o, V) else o)
    def __gt__(self, o):
        return self.n > (o.n if isinstance(o, V) else o)
    def __repr__(self):
        return "V(" + repr(self.n) + ")"
class W:
    def __rmul__(self, o):
        return "W.rmul"
    def __radd__(self, o):
        return "W.radd"
    def __eq__(self, o):
        return True
def tryit(f):
    try:
        return f()
    except TypeError as e:
        return "TypeError: " + str(e)
v = V(1)
print(v + V(2), v + 3, 3 + v, 2.5 + v, tryit(lambda: v + 2.5), tryit(lambda: v + "s"), tryit(lambda: "s" + v), tryit(lambda: v * 2), v * W(), v + W(), 1 + W(), "s" * W() if False else tryit(lambda: [1] + W()))
print(v == V(1), v == 1, 1 == v, v != V(1), v == W(), W() == v, v < 2, 2 > v, 0 < v, sorted([V(3), V(1), V(2)]), max(V(1), V(5)), sum([V(1), V(2)], V(0)), tryit(lambda: sum([V(1), V(2)])))
