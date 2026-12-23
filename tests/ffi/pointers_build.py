"""char, char *, pointers and an opaque struct as a cffi module, _tiny_pointers
(tests/ffi/pointers.py, pointer_errors.py). tiny_find's cdef leaves const out where the header has
it, and tiny_reverse's result is the header's size_t: cffi takes the first, and so does Snakehead."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    char tiny_upper(char c);
    int64_t tiny_sum(const int32_t *xs, size_t n);
    void tiny_fill(int32_t *xs, size_t n, int32_t first);
    const char *tiny_greeting(void);
    char *tiny_find(char *s, char c);
    size_t tiny_reverse(char *s);
    uint32_t tiny_checksum(const unsigned char *p, size_t n);
    void *tiny_same(void *p);
    double *tiny_table(void);
    int tiny_split(const char *s, char sep, const char *parts[], int max);

    typedef struct tiny_box tiny_box;
    tiny_box *tiny_box_new(int value);
    int tiny_box_get(const tiny_box *b);
    void tiny_box_free(tiny_box *b);

    size_t strlen(const char *);
    int helper_peek(void **slot);
""")
ffibuilder.set_source(
    "_tiny_pointers",
    """
#include <string.h>
#include "tiny.h"
static int helper_peek(void **slot) { return *slot != NULL; }
""",
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
