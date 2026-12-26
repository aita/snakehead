from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    double cbrt(double x);
    double frexp(double x, int *exponent);
""")
ffibuilder.set_source("_m", "#include <math.h>", libraries=["m"])

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
