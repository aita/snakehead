# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A name is a module constant only where nothing nearer binds it.
import struct
D = b"\x01\x00\xfe\xff"
def rd(d, fmt): return struct.unpack_from(fmt, d)

F = "<h"
def g(F): return rd(D, F)
print(g("<i"), g(F))
def h():
    F = "<b"
    return rd(D, F)
def i():
    out = []
    for F in ("<b", "<i"): out.append(rd(D, F))
    return out
def j(): return [rd(D, F) for F in ("<b", "<i")], (lambda F: rd(D, F))("<I"), list(rd(D, F) for F in ["<b"])
def k(F):
    def inner(): return rd(D, F)
    return inner()
def l():
    def inner(F="<b"): return rd(D, F)
    return inner(), inner("<i")
def m():
    try: raise ValueError("<b")
    except ValueError as F: return rd(D, str(F))
def n(x):
    match x:
        case [F, _]: return rd(D, F)
        case F: return rd(D, F)
def o():
    with C() as F: return rd(D, F)
def p():
    if (F := "<b"): return rd(D, F)
class C:
    F = "<i"
    def __enter__(self): return "<b"
    def __exit__(self, *a): pass
    def r(self, F): return rd(D, F)
    x = rd(D, F)
print(h(), i(), j(), k("<i"), l(), m(), n(["<b", 1]), n("<i"), o(), p(), C().r("<b"), C.x)
for F2 in ("<b", "<i"): print(rd(D, F2))
print([rd(D, F) for F in ("<b", "<i")], rd(D, F))

F = "<h"
class R:
    def __init__(self, F): self.s = struct.Struct(F)
    def go(self): return self.s.unpack_from(D)
print(R("<i").go(), R("<b").go())
class Q:
    def __init__(self): self.q = struct.Struct(F)
    def go(self): return self.q.unpack_from(D)
print(Q().go())
class W:
    def __init__(self, fmts):
        for F in fmts: self.w = struct.Struct(F)
    def go(self): return self.w.unpack_from(D)
print(W(["<b", "<i"]).go())
