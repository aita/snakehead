"""A second cffi module, _tiny_edges, for tests/ffi/edges.py: it has no extern "Python" function of
its own but calls one of _tiny_callbacks through a pointer, writes to its `char *` argument, and has
names and constants at the edges of what the compiler keeps."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define EDGE_ALL 0xFFFFFFFFFFFFFFFF
    #define EDGE_TOP 9223372036854775808
    #define EDGE_MOST 0x7FFFFFFFFFFFFFFF
    enum edge_color { EDGE_RED, EDGE_GREEN = 5, EDGE_LEAF = 5, EDGE_COLD = -3, EDGE_HEADER = ... };
    typedef enum { EDGE_UP, EDGE_DOWN } edge_dir;
    enum shade { SHADE_DARK };
    enum shade_names { SHADE_NAMED = 1 };
    enum shade_N { SHADE_N = 1 };
    typedef enum { UA, UB = -2 } ui_mode;
    typedef struct { int first, second; } edge;
    typedef struct { char pad[16]; int first, second; } edge_P;
    typedef struct { bool on; } edge_flag;

    int edge_each(int n, int (*visit)(int, void *), void *data);
    char *edge_shout(char *s);
    edge *edge_one(void);
""")
ffibuilder.set_source("_tiny_edges", """
#include <stdbool.h>
#define EDGE_ALL 0xFFFFFFFFFFFFFFFF
#define EDGE_TOP 9223372036854775808u
#define EDGE_MOST 0x7FFFFFFFFFFFFFFF
enum edge_color { EDGE_RED, EDGE_GREEN = 5, EDGE_LEAF = 5, EDGE_COLD = -3, EDGE_HEADER = 9 };
typedef enum { EDGE_UP, EDGE_DOWN } edge_dir;
enum shade { SHADE_DARK };
enum shade_names { SHADE_NAMED = 1 };
enum shade_N { SHADE_N = 1 };
typedef enum { UA, UB = -2 } ui_mode;
typedef struct { int first, second; } edge;
typedef struct { char pad[16]; int first, second; } edge_P;
typedef struct { bool on; } edge_flag;

static int edge_each(int n, int (*visit)(int, void *), void *data)
{
    int s = 0;
    for (int i = 0; i < n; i++)
        s += visit(i, data);
    return s;
}
static char *edge_shout(char *s)
{
    for (char *p = s; *p; p++)
        if (*p >= 'a' && *p <= 'z')
            *p = (char)(*p - 32);
    return s;
}
static edge *edge_one(void)
{
    static edge e = {1, 2};
    return &e;
}
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
