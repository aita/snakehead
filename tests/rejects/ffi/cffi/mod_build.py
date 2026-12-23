"""A cffi module for snakehead.ffi's rejects (tests/rejects/ffi)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int add(int a, int b);
    double half(double x);
    bool flip(bool b);
    void reset(void);
    size_t length(const char *s);
    int sum(const int *xs, int n);
    typedef struct box box;
    box *open_box(void);
    typedef struct point { int x, y; char name[8]; } point;
    struct part { int id; ...; };
    int norm(point p);
    extern "Python" int visit(int value, void *data);
""")
ffibuilder.set_source("_mod", '#include "mod.h"', libraries=["mod"])
