# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""json of classes below list and dict: dumps() asks no __len__ or __bool__ of them, dump() does."""
import io
import json


class D(dict):
    def __len__(self): return 0
    def items(self): return [("own", 1)]
class L(list):
    def __len__(self): return 0
class M(list):
    def __bool__(self): return False
class E(dict):
    def __bool__(self): return False
class G(dict):
    def __getitem__(self, k): return "g"
def go(o, **k):
    f = io.StringIO()
    json.dump(o, f, **k)
    return json.dumps(o, **k), f.getvalue()
for k in ({}, {"indent": 1}, {"sort_keys": True}):
    for o in (D(a=1), D(), L([1, 2]), L(), M([1]), E(a=2), {"x": L([3])}, [D(q=1)], G(b=1), G({1: 2})):
        print(go(o, **k))
class A:
    def __init__(self): self.x = 1; self.t = (1, 2)
a = A()
print(json.dumps(a.__dict__), json.dumps(vars(a)), dict.__len__(a.__dict__), dict.get(vars(a), "x"), dict.keys(vars(a)))
vars(a).update({"x": 5}, y=6); print(a.x, a.__dict__)
try: vars(a).update(None)
except TypeError as e: print(e)
