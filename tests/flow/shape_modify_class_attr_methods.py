# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Cfg:
    scale = 2
    names = ("a", "b")
    lookup = {"a": 1}
    def get(self, v):
        return v * self.scale
    def name(self, i):
        return self.names[i]
c = Cfg()
print(c.get(3), c.name(0), c.lookup["a"] + 1)
Cfg.scale = 0.5
Cfg.names = ["x", 1]
Cfg.lookup["a"] = "s"
print(c.get(3), c.name(1), c.lookup["a"] * 2)
Cfg.scale = "ab"
c.lookup = {"a": [0]}
print(c.get(2), Cfg().get(2), c.lookup["a"], Cfg.lookup["a"], Cfg().lookup["a"])
class Counter:
    n = 0
    def bump(self):
        self.n += 1
        return self.n
k1, k2 = Counter(), Counter()
print(k1.bump(), k1.bump(), k2.bump(), Counter.n)
Counter.n = 1.5
print(k1.bump(), k2.bump(), Counter().bump())
