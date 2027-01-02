# SPDX-License-Identifier: MIT
# snakehead: mode=python
import os
x = 1
del x
try: x
except NameError as e: print(e)
a, b, c = 1, 2, [3, 4]
del a, (b, c[0])
try: print(a)
except NameError as e: print(e)
print(c)
x = "again"; print(x)
def f(): return 1
g = f
del f
try: f()
except NameError as e: print(e)
print(g())
class K: pass
k = K()
del K
print(type(k).__name__)
for i in range(3): pass
del i
def h():
    try: return i
    except NameError as e: return str(e)
print(h())
def loc():
    y = 1
    del y
    try: y
    except UnboundLocalError as e: print(e)
    for z in [1, 2]:
        w = z
        del w, z
loc()
del os
try: del x, x
except NameError as e: print(e)
