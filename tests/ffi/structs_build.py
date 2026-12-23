"""Structs and unions as a cffi module, _tiny_structs (tests/ffi/structs.py): members of every
kind, arrays and structs inside structs, a union, one that leaves members to the header (...;),
and structs passed and returned by value, by the library and by set_source's code."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    enum tiny_shape { TINY_DOT, TINY_LINE };
    typedef struct tiny_point {
        int x, y;
        double weight;
        char tag, name[8];
        int32_t history[3];
        struct tiny_point *next;
        signed char small;
        bool on;
        float ratio;
        uint64_t big;
        enum tiny_shape shape;
        const char *label;
    } tiny_point;
    typedef struct { tiny_point lo, hi; int cells[2][3]; tiny_point *corners[2]; } tiny_rect;
    union tiny_word { uint32_t whole; float real; unsigned char bytes[4]; };
    struct tiny_stat { long long size; ...; };
    typedef struct { unsigned char r, g, b; } tiny_rgb;

    tiny_point tiny_point_make(int x, int y);
    int tiny_point_sum(tiny_point p);
    void tiny_point_move(tiny_point *p, int dx, int dy);
    int tiny_point_chain(const tiny_point *p);
    void tiny_rect_init(tiny_rect *r);
    tiny_rect *tiny_rect_shared(void);
    int tiny_stat_get(const char *path, struct tiny_stat *out);
    tiny_rgb helper_mix(tiny_rgb a, tiny_rgb b, float t);
    uint32_t helper_points(tiny_point *ps, size_t n);
""")
ffibuilder.set_source(
    "_tiny_structs",
    """
#include "tiny.h"
static tiny_rgb helper_mix(tiny_rgb a, tiny_rgb b, float t)
{
    tiny_rgb c;
    c.r = (unsigned char)((float)a.r + ((float)b.r - (float)a.r) * t);
    c.g = (unsigned char)((float)a.g + ((float)b.g - (float)a.g) * t);
    c.b = (unsigned char)((float)a.b + ((float)b.b - (float)a.b) * t);
    return c;
}
static uint32_t helper_points(tiny_point *ps, size_t n)
{
    uint32_t s = 0;
    for (size_t i = 0; i < n; i++)
        s = s * 10 + (uint32_t)ps[i].x;
    return s;
}
""",
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
