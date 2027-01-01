# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A constant that has no value yet, and a function bound again.
import struct
D = b"\x01\x00\xfe\xff"
def rd(d, fmt): return struct.unpack_from(fmt, d)

def use(): return rd(D, LATE)
try: print(use())
except NameError as e: print(e)
LATE = "<h"
print(use())
class U:
    def go(self): return rd(D, LATER)
try: print(U().go())
except NameError as e: print(e)
LATER = "<b"
print(U().go())
def field(): return struct.Struct(LAST).unpack_from(D)
def tr(f):
    try: return f()
    except NameError as e: return str(e)
print(tr(field)); LAST = "<h"; print(tr(field))

F1 = "<h"
def g1(): return rd(D, F1)
print(g1())
F1 = "<b"
print(g1())

class T:
    def take(self, d, fmt): return struct.unpack_from(fmt, d)
    def go(self): return self.take(D, "<h")
t = T(); print(t.go()); t.take = lambda d, fmt: ("mine", fmt); print(t.take(D, "<h"))

F = "<h"
def change(v):
    global F
    F = v
def g(): return rd(D, F)
print(g()); change("<b"); print(g())
G = "<h"
def g2(): return rd(D, G)
for G in ("<b", "<i"): print(g2())
if len(D) > 2: K = "<b"
else: K = "<h"
def g3(): return rd(D, K)
print(g3())

def f(d, fmt, n=-1, t=(1, 2), z=None): return struct.unpack_from(fmt, d), n, t, z
print(f(D, "<h"), f(D, "<b", 5), f(D, fmt="<i", z=3))
def h(d, fmt="<h"): return struct.unpack_from(fmt, d)
print(h(D), h(D, "<b"), h(D, fmt="<i"))
def r(d, fmt, k):
    if k == 0: return struct.unpack_from(fmt, d)
    return r(d, fmt, k - 1)
print(r(D, "<h", 3))
def s(d, fmt): fmt += "h"; return struct.unpack_from(fmt, d)
print(s(D, "<h"))
def u(d, fmt):
    for _ in range(2): r = struct.unpack_from(fmt, d); fmt = "<b"
    return r
print(u(D, "<h"))
