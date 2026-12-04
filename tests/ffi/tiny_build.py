"""tiny.c's functions as a cffi module, _tiny (tests/ffi/tiny.py). CPython builds it with the
real cffi from this directory (tests/ffi_test.py: include_dirs and library_dirs are relative to
it); Snakehead reads it, finds the library by its key in snakehead.build and puts it next to
the executable."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef uint32_t tiny_flags;

    int8_t tiny_add_i8(int8_t a, int8_t b);
    uint8_t tiny_add_u8(uint8_t a, uint8_t b);
    int16_t tiny_add_i16(int16_t a, int16_t b);
    uint16_t tiny_add_u16(uint16_t a, uint16_t b);
    int32_t tiny_add_i32(int32_t a, int32_t b);
    uint32_t tiny_add_u32(uint32_t a, uint32_t b);
    int64_t tiny_add_i64(int64_t a, int64_t b);
    uint64_t tiny_mul_u64(uint64_t a, uint64_t b);
    uint64_t tiny_u64_max(void);
    size_t tiny_twice(size_t n);
    ptrdiff_t tiny_negate(ptrdiff_t n);
    unsigned int tiny_uint(unsigned int n);
    unsigned long tiny_ulong(unsigned long n);
    short tiny_short(short n);
    signed char tiny_schar(signed char n);
    float tiny_half(float x);
    double tiny_mix(int a, double b, long long c);
    bool tiny_not(bool b);
    void tiny_store(int v);
    int tiny_load(void);
    tiny_flags tiny_flip(tiny_flags f);   /* a typedef of the cdef's own */
""")
ffibuilder.set_source(
    "_tiny",
    '#include "tiny.h"',
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
