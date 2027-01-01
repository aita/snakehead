# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A descriptor of typed code in a class of dynamic code
from typed import Int, Owner
class P(Owner):
    x = Int(4)
p = P()
print(p.x, P.x.low, type(P.x).__name__); p.x = 6; print(p.x, getattr(P, "x").low)
