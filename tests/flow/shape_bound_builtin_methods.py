# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
xs = []
add = xs.append
add(1); add("a"); add(2.5)
d = {}
put = d.setdefault
put("a", 1); put("b", "s")
get = d.get
up = "abc".upper
joiner = ",".join
fmt = "{}-{}".format
ops = [len, str, repr, abs, type]
print(xs, d, get("a") + 1, get("zz"), up(), joiner(["x", "y"]), fmt(1, "a"), [op(-2.5) if op is not len else op("xyz") for op in ops][:4])
class Box:
    def __init__(self):
        self.items = []
        self.push = self.items.append
        self.size = self.items.__len__
b = Box()
b.push(1); b.push("s"); b.push(None)
print(b.items, b.size(), max(["a", "bb"], key=len))
m = xs.pop
print(m(), m(0), xs, [f(4) for f in (float, int, str, bool, lambda v: v)])
