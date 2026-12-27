# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
def echo():
    got = 0
    while True:
        got = yield got * 2
g = echo()
print(next(g), g.send(1), g.send("ab"), g.send(2.5), g.send([1]), g.send(True))
def acc():
    total = 0
    while True:
        v = yield total
        if v is None:
            return
        total += v
a = acc()
next(a)
print(a.send(1), a.send(2.5), a.send(2 ** 70), a.send(True))
