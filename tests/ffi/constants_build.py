"""Integer constants and enums as a cffi module, _tiny_constants (tests/ffi/constants.py): a #define
with its value, or with the header's (...), enumerators, `static const int`."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    #define TINY_MAX 42           /* the cdef's value, checked against the header's */
    #define TINY_MASK 0xff
    #define TINY_LOW -7
    #define TINY_VERSION ...      // the header's
    #define TINY_HUGE ...
    #define TINY_BYTE ...
    #define TINY_FLAGS 0x2A
    static const int TINY_STATIC;
    static const double TINY_RATIO;
    static const float TINY_THIRD;
    static const char TINY_CHAR;
    static const bool TINY_YES;
    static char *const TINY_NAME;
    static const char *const TINY_WORDS;
    typedef void (*tiny_free_fn)(void *);
    static const tiny_free_fn TINY_TRANSIENT;

    enum tiny_color { TINY_RED, TINY_GREEN = 5, TINY_BLUE = ..., ... };
    typedef enum { TINY_UP = -1, TINY_DOWN = 1 << 3, TINY_SIDE = TINY_DOWN | 1 } tiny_dir;
    enum { TINY_LETTER = 'A', TINY_LAST = ... };

    enum tiny_color tiny_next(enum tiny_color c);
    tiny_dir tiny_turn(tiny_dir d);
    int tiny_total(int xs[TINY_MAX]);
""")
ffibuilder.set_source("_tiny_constants", """
#define TINY_MAX (40 + 2)
#define TINY_MASK 255u
#define TINY_LOW -7
#define TINY_VERSION (3 * 100 + 7)
#define TINY_HUGE 0xfffffffffffffff0ULL
#define TINY_BYTE ((signed char)-100)
#define TINY_FLAGS 42
static const int TINY_STATIC = 9;
#define TINY_RATIO (1.0 / 8)
#define TINY_THIRD (1.0f / 3)
static const char TINY_CHAR = 'q';
#define TINY_YES 1
#define TINY_NAME "tiny"
static const char *const TINY_WORDS = "two words";
typedef void (*tiny_free_fn)(void *);
#define TINY_TRANSIENT ((tiny_free_fn)-1)
enum tiny_color { TINY_RED, TINY_GREEN = 5, TINY_MORE, TINY_BLUE = 77 };
typedef enum { TINY_UP = -1, TINY_DOWN = 8, TINY_SIDE } tiny_dir;
enum { TINY_LETTER = 65, TINY_LAST = 1000 };

static enum tiny_color tiny_next(enum tiny_color c) { return c == TINY_RED ? TINY_GREEN : TINY_BLUE; }
static tiny_dir tiny_turn(tiny_dir d) { return d == TINY_UP ? TINY_DOWN : TINY_UP; }
static int tiny_total(int *xs)
{
    int s = 0;
    for (int i = 0; i < TINY_MAX; i++)
        s += xs[i];
    return s;
}
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
