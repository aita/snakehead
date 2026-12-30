# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
g = 1
def read():
    return g * 2
print(read())
def setg(v):
    global g
    g = v
setg(2.5)
print(read())
setg([1])
print(read())
