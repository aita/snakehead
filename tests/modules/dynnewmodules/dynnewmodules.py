# SPDX-License-Identifier: MIT
# snakehead: mode=python

from made import M, Bodies
class L:
    def low(self): return self.made
class D(L, M): pass
class E(L, Bodies): pass
d = D(4); print(d.made, isinstance(d, M), type(d).__name__, d.low())
print(E.table, E.size, E.table is Bodies.table)
Bodies.size = 9; print(E.size)
k = D; print(k(5).low())
