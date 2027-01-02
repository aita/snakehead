# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A function imported inside another, and a method of an object that may be None: no copies' names are seen.
import struct
D = b"\x01\x00\xfe\xff"
def a():
    from lib import f
    return f(D, "<h"), f(D, "<b")
print(a())
def b():
    import lib
    return lib.f(D, "<h")
print(b())
class T:
    def __init__(self): self.v = 1
    def take(self, d, fmt): return struct.unpack_from(fmt, d)
class H:
    def __init__(self): self.t = None
    def go(self, d): return self.t.take(d, "<h")
h = H()
try: h.go(b"ab")
except AttributeError as e: print(e)
h.t = T(); print(h.go(b"ab"))

def outer(D2):
    from struct import unpack_from as rd2
    return rd2("<h", D2)
print(outer(D))
