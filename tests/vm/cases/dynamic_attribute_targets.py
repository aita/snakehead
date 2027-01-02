# SPDX-License-Identifier: MIT
# snakehead: mode=python
import contextlib
class O: pass
o = O(); d = {}
for o.x in [1, 2]: print(o.x)
for d["k"], (o.y, z) in [(1, (2, 3)), (4, (5, 6))]: print(d, o.y, z)
def f():
    p = O()
    for p.i in range(3): pass
    else: print("else", p.i)
    with contextlib.nullcontext(5) as p.c, contextlib.nullcontext(p.c + 1) as e: print(p.c, e)
    return p.i
print(f())
