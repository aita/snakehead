# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Acc:
    def __init__(self):
        self.v = 0
        self.items = []
        self.name = None
    def add(self, x):
        self.v = self.v + x
        self.items.append(x)
        return self.v
    def rename(self, n):
        self.name = n
        return self
a = Acc()
print(a.add(1), a.add(2))
print(a.add(0.5), a.rename("n").name, a.rename(5).name + 1)
b = Acc()
b.v = "s"
print(b.add("t"), b.items, a.items)
c = Acc()
c.v = [0]
print(c.add([1]), c.rename(None).name, c.rename(b).name.v)
def fill(acc, vals):
    for v in vals:
        acc.add(v)
    return acc.v
print(fill(Acc(), [1, 2, 3]), fill(Acc(), [1, 2.0]), fill(Acc(), [2 ** 63, 2 ** 63]), fill(Acc(), [True, True]))
