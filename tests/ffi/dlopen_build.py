"""snakehead.ffi, cffi's ABI mode: tiny.h's functions, of a library the program opens itself with
ffi.dlopen (dlopen.py). No C source: the cdef says all there is to know of them. (Two functions no
library has, and one of the C runtime.)"""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define LIMIT 12
    #define LEAST -9223372036854775807
    enum tiny_shape { TINY_DOT, TINY_LINE };
    enum dl_sign { DL_LESS = -1, DL_SAME, DL_MORE };
    typedef enum { DL_RED, DL_GREEN = 0xFFFFFFFF } dl_color;
    typedef enum { DL_DOWN = -5, DL_UP } dl_way;
    typedef struct { dl_color color; dl_way way; int after; } dl_paint;
    enum { DL_FAR = 0x100000000 };
    typedef uint32_t tiny_flags;
    typedef struct tiny_box tiny_box;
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
    typedef struct { unsigned char r, g, b; } tiny_rgb;
    typedef int (*tiny_visit)(int value, void *data);

    int8_t tiny_add_i8(int8_t a, int8_t b);
    uint8_t tiny_add_u8(uint8_t a, uint8_t b);
    int32_t tiny_add_i32(int32_t a, int32_t b);
    int64_t tiny_add_i64(int64_t a, int64_t b);
    uint64_t tiny_mul_u64(uint64_t a, uint64_t b);
    uint64_t tiny_u64_max(void);
    unsigned int tiny_uint(unsigned int n);
    signed char tiny_schar(signed char n);
    float tiny_half(float x);
    double tiny_mix(int a, double b, long long c);
    bool tiny_not(bool b);
    void tiny_store(int v);
    int tiny_load(void);
    int tiny_absent(void);
    tiny_flags tiny_flip(tiny_flags f);
    char tiny_upper(char c);
    int64_t tiny_sum(const int32_t *xs, size_t n);
    const char *tiny_greeting(void);
    char *tiny_find(const char *s, char c);
    tiny_box *tiny_box_new(int value);
    int tiny_box_get(const tiny_box *b);
    void tiny_box_free(tiny_box *b);
    tiny_point tiny_point_make(int x, int y);
    int tiny_point_sum(tiny_point p);
    void tiny_point_move(tiny_point *p, int dx, int dy);
    int tiny_each(int n, tiny_visit visit, void *data);
    int tiny_nowhere_else(dl_color c, dl_way w);
    int tiny_nowhere(enum tiny_shape a, enum dl_sign b);
""")
ffibuilder.set_source("_tiny_dl", None)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
