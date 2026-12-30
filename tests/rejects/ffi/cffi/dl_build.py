"""A cffi module whose library the program opens with ffi.dlopen (tests/rejects/ffi/dlopen_*.py)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define LIMIT 3
    int add(int a, int b);
    void *open_it(void);
    void close_two(void *p, int n);
    typedef int (*hook)(double);
    hook last_hook(void);
""")
ffibuilder.set_source("_dl", None)
