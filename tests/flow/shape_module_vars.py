# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
count = 0
total = 0
names = []
last = None
cache = {}
def record(v):
    global count, total, last
    count += 1
    total = total + v if not isinstance(v, str) else total
    names.append(v)
    last = v
    cache[v if not isinstance(v, list) else tuple(v)] = count
    return count
for v in [1, 2.5, "s", True, 2 ** 70, None if False else 0, (1, 2)[0], "t"]:
    record(v)
print(count, total, names, last, sorted(cache.values()), cache[1], cache["s"])
LIMIT = 10
def over(v):
    return v > LIMIT
print(over(11), over(9.5))
LIMIT = 2.5
print(over(3), over(True))
LIMIT = "m"
print(over("z"), [over(s) for s in ["a", "n"]])
flag = None
def setflag(v):
    global flag
    flag = v
    return flag
print(setflag(1), setflag("x"), setflag([1]), flag * 2)
