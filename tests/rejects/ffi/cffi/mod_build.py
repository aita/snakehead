"""A cffi module for snakehead.ffi's rejects (tests/rejects/ffi)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int add(int a, int b);
    double half(double x);
    bool flip(bool b);
    void reset(void);
""")
ffibuilder.set_source("_mod", '#include "mod.h"', libraries=["mod"])
