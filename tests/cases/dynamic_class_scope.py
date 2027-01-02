# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What a comprehension or a lambda in a class body reads is the module's name, not the class's.
from enum import Enum
x = "g"
class C:
    x = 1
    y = [x for _ in range(2)]
    w = [i for i in range(x)]
    v = x
    u = {k: x for k in "a"}
    t = (lambda: x)()
    s = list(x for _ in "a")
    r = [x for x in "ab"]
    q = lambda x=x: x
    p = [(x, i) for i in (x, 2) if x]
print(C.y, C.w, C.v, C.u, C.t, C.s, C.r, C.q(), C.x, C.p)
class E(Enum):
    A = 1
    B = A + 1
    D = sum([A for A in (3, 4)])
print(list(E))
