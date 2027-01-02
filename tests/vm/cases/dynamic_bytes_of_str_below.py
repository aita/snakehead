# SPDX-License-Identifier: MIT
# snakehead: mode=python
# bytes() and bytearray() of an object of a class below str, with an __index__ too; complex() of None
class S(str):
    def __index__(self): return 3
def t(f):
    try: print(repr(f()))
    except Exception as e: print(type(e).__name__, e)
v = None
t(lambda: complex(5, None)); t(lambda: complex(5, v)); t(lambda: complex(None)); t(lambda: complex(v)); t(lambda: complex(v, 1)); t(lambda: complex("1", 2)); t(lambda: complex(1, "2")); t(lambda: complex(real=1, imag=None))
t(lambda: complex(1, imag=v))
s = S("a")
t(lambda: bytes(s)); t(lambda: bytearray(s)); t(lambda: bytes(S("a"))); t(lambda: bytes(s, "ascii"));
def g(c, x): return c(x)
t(lambda: g(bytes, s)); t(lambda: g(bytearray, s)); t(lambda: g(bytes, "a"))
class B(bytes): pass
class WB(str):
    def __bytes__(self): return b"own"
    def __index__(self): return 2
t(lambda: bytes(B(b"xy"))); t(lambda: bytes(WB("q"))); t(lambda: bytearray(WB("q"))); t(lambda: bytes(WB("q"), "ascii")); t(lambda: bytearray(s, encoding="utf-8")); t(lambda: str(s)); t(lambda: bytes(source=s))
