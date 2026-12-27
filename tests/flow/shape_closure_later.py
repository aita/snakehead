# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def make():
    x = 1
    def get():
        return x * 2
    def set(v):
        nonlocal x
        x = v
    return get, set
get, set_ = make()
print(get())
set_("ab")
print(get())
set_(2.5)
print(get())
def counter():
    n = 0
    def step(by=1):
        nonlocal n
        n = n + by
        return n
    return step
s = counter()
print(s(), s(2), s(0.5), s(True))
fs = [lambda i=i: i * 2 for i in [1, "a", 2.5]]
print([f() for f in fs])
gs = []
for v in [1, "b"]:
    gs.append(lambda: v * 2)
print([g() for g in gs])
