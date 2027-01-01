# SPDX-License-Identifier: MIT
# functools.total_ordering: the orders it makes ask the one that the class has, with what they are given (flow_test.py)
from functools import total_ordering
import functools
@total_ordering
class V:
    def __init__(self, p): self.p = p
    def __eq__(self, o): return self.p == o.p if isinstance(o, V) else NotImplemented
    def __lt__(self, o): return self.p < o.p if isinstance(o, V) else NotImplemented
print(V(1) < V(2), V(1) >= V(2), V(2) > V(1), V(1) <= V(1), max(V(1), V(3)).p, sorted([V(3), V(1)])[0].p)
try: V(1) >= 3
except TypeError as e: print(e)
@functools.total_ordering
class W:
    def __init__(self, n): self.n = n
    def __eq__(self, o): return self.n == o.n
    def __ge__(self, o): return self.n >= o.n
print(W(1) < W(2), W(2) <= W(2), W(3) > W(3))
