# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class C:
    def m(self):
        return 1
    def use(self):
        return self.m() + self.m()
a, b = C(), C()
print(a.use(), b.use())
a.m = lambda: "s"
print(a.use(), b.use())
b.m = lambda: 2.5
print(a.use(), b.use(), C().use())
def other():
    return [0]
a.m = other
print(a.use())
