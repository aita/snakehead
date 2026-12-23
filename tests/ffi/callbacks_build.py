"""extern "Python" functions as a cffi module, _tiny_callbacks (tests/ffi/callbacks.py): called by
the library through a pointer and by set_source's code by name, of each kind of argument and
result, one the program leaves undefined."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef int (*tiny_visit)(int value, void *data);
    typedef struct { int x, y; } tiny_pair;
    int tiny_each(int n, tiny_visit visit, void *data);
    void tiny_sort(int *xs, size_t n, int (*compare)(const int *, const int *));

    extern "Python" int on_visit(int value, void *data);
    extern "Python" int by_last_digit(const int *a, const int *b);
    extern "Python" {
        double on_mix(double a, float b, bool c, char d, unsigned long long e);
        void on_event(const char *name);
        tiny_pair on_pair(tiny_pair p, tiny_pair *q);
        const char *on_name(void);
        int on_undefined(int x);
        signed char on_small(int x);
    }
    extern "Python+C" int on_exported(int x);

    double helper_mix(void);
    void helper_event(const char *name, int times);
    int helper_pair(int x);
    int helper_name(void);
    int helper_undefined(void);
    int helper_small(int x);
    int helper_exported(int x);
    int helper_nested(int depth);
    extern "Python" int on_nested(int depth);
    enum cb_mode { CB_OFF, CB_ON };
    extern "Python" enum cb_mode on_mode(enum cb_mode m);
    int helper_mode(int x);
""")
ffibuilder.set_source(
    "_tiny_callbacks",
    """
#include <string.h>
#include "tiny.h"
typedef struct { int x, y; } tiny_pair;
enum cb_mode { CB_OFF, CB_ON };
static enum cb_mode on_mode(enum cb_mode m);
static double on_mix(double a, float b, bool c, char d, unsigned long long e);
static void on_event(const char *name);
static tiny_pair on_pair(tiny_pair p, tiny_pair *q);
static const char *on_name(void);
static int on_undefined(int x);
static signed char on_small(int x);
static int on_nested(int depth);
int on_exported(int x);

static double helper_mix(void) { return on_mix(0.5, 0.25f, true, 'c', 1ULL << 63); }
static void helper_event(const char *name, int times)
{
    while (times-- > 0)
        on_event(name);
}
static int helper_pair(int x)
{
    tiny_pair p = {x, x + 1}, q = {10, 20}, r = on_pair(p, &q);
    return r.x * 10000 + r.y * 100 + q.x;
}
static int helper_name(void) { const char *s = on_name(); return s == NULL ? -1 : (int)strlen(s); }
static int helper_undefined(void) { return on_undefined(5); }
static int helper_mode(int x) { return (int)on_mode((enum cb_mode)x); }
static int helper_small(int x) { return on_small(x); }
static int helper_exported(int x) { return on_exported(x) + 1; }
static int helper_nested(int depth) { return depth == 0 ? 1 : 2 * on_nested(depth - 1); }
""",
    libraries=["tiny"],
    include_dirs=["."],
    library_dirs=["../../build/ffi"],
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
