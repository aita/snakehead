# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class C:
    x = 1
    names = []
    def get(self):
        return self.x * 2
a, b = C(), C()
print(a.get(), b.get())
a.x = "s"
print(a.get(), b.get(), C.x)
C.x = 2.5
print(a.get(), b.get(), C().get())
b.names.append(1)
a.names = ["own"]
print(a.names, b.names, C.names)
class D(C):
    x = [1]
print(D().get(), D.x, C.x)
