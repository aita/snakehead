# SPDX-License-Identifier: MIT
# snakehead: mode=python
# with (a as b, c as d): the items in parentheses
import io
class C:
    def __init__(self, n): self.n = n
    def __enter__(self): print("in", self.n); return self.n
    def __exit__(self, *a): print("out", self.n)
with (C(1) as a, C(2) as b): print(a, b)
with (C(1), C(2) as b,): print(b)
with (C(3) as a): print(a)
with (C(4)): pass
with (C(5), C(6)): pass
with (C(7), C(8),): pass
with (C(9)) as x: print(x)
with (C(10)), C(11) as y: print(y)
with (
    C(12) as p,
    C(13) as q,
    C(14)
): print(p + q)
try:
    with (C(1), C(2))[0] as z: print(z)
except Exception as e: print(e)
