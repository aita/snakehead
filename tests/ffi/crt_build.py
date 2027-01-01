"""The C runtime's scalar functions as a cffi module, _crt (tests/ffi/crt.py): no libraries, so
the functions are linked. CPython builds it with the real cffi (tests/ffi_test.py); Snakehead
reads it (build-files in [ffi] of snakehead.toml)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int abs(int);
    long labs(long);
    long long llabs(long long);
    double sqrt(double);
    double pow(double, double);
    double floor(double);
    float sqrtf(float);
""")
ffibuilder.set_source("_crt", """
#include <math.h>
#include <stdlib.h>
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
