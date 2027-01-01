# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A parameter's name bound again inside, and defaults that are one value for all calls.
import struct
D = b"\x01\x00\xfe\xff"
def rd(d, fmt): return struct.unpack_from(fmt, d)

def f(d, fmt):
    def g(x):
        match x:
            case [fmt, _]: return fmt
            case {"k": fmt}: return fmt
            case str() as fmt: return fmt
        return "none"
    return struct.unpack_from(fmt, d), g([5, 6]), g({"k": 1}), g("s"), g(1)
print(f(D, "<h"), f(D, "<b"))
def e(d, fmt):
    def g():
        try: raise ValueError("v")
        except ValueError as fmt: return str(fmt)
    return struct.unpack_from(fmt, d), g()
print(e(D, "<h"))
def h(d, fmt):
    def g():
        for fmt in (1, 2): pass
        return fmt
    def w():
        if (fmt := 3): return fmt
    def nn():
        nonlocal fmt
        fmt = "changed"
    def dd():
        def fmt(): return "fn"
        return fmt()
    def ii():
        import math as fmt
        return fmt.pi
    a = struct.unpack_from(fmt, d)
    r = a, g(), w(), dd(), ii(), [fmt for fmt in "ab"], (lambda fmt: fmt)(9)
    nn()
    return r, fmt
print(h(D, "<h"), h(D, "<b"))

def acc(d, fmt, got=[]):
    got.append(struct.unpack_from(fmt, d)[0])
    return got
print(list(acc(D, "<h")), list(acc(D, "<b")), list(acc(D, "<h", [7])))
def t():
    print("t")
    return 5
def kk(d, fmt, k=t()): return struct.unpack_from(fmt, d), k
print(kk(D, "<h"), kk(D, "<b"))
class M:
    def acc2(self, d, fmt, *, got={}):
        got[fmt] = struct.unpack_from(fmt, d)[0]
        return dict(got)
print(M().acc2(D, "<h"), M().acc2(D, "<b"))
