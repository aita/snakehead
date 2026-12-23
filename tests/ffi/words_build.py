"""A cffi module whose cdef names only the <stdint.h> types that no other test has (_tiny_words,
tests/ffi/words.py): no int64_t and no long, so that the generated C++ needs their header for
them alone."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    intptr_t word_minus(intptr_t x);
    uintptr_t word_not(uintptr_t x);
    intmax_t word_low(void);
    uintmax_t word_high(void);
""")
ffibuilder.set_source("_tiny_words", """
#include <stdint.h>
static intptr_t word_minus(intptr_t x) { return -x; }
static uintptr_t word_not(uintptr_t x) { return ~x; }
static intmax_t word_low(void) { return INTMAX_MIN; }
static uintmax_t word_high(void) { return UINTMAX_MAX; }
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
