"""What a header defines as a macro, declared as a function (tests/ffi/macros.py), and code of
set_source's own that calls the library: cffi's C calls each by its name."""

from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int32_t tiny_twice_and(size_t n, int32_t more);
    void tiny_store_twice(int v);
    int tiny_load(void);
    int8_t tiny_add_i8(int8_t a, int8_t b);
    unsigned int least(unsigned int a, unsigned int b);
""")
ffibuilder.set_source(
    "_tiny_macros",
    """
    #include "tiny.h"
    #define tiny_twice_and(n, more) ((int32_t)tiny_twice(n) + (more))
    #define tiny_store_twice(v) tiny_store((v) * 2)
    /* the library's function under another name */
    #define tiny_add_i8 add_and_one
    static int8_t add_and_one(int8_t a, int8_t b) { return (int8_t)(tiny_add_u8((uint8_t)a, (uint8_t)b) + 1); }
    #define least(a, b) ((a) < (b) ? (a) : (b))
    """,
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
