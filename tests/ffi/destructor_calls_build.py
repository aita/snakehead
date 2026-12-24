"""A destructor (ffi.gc) that calls the program, as a cffi module, _tiny_gc_calls (tests/ffi/destructor_calls.py,
destructors_end.py)."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef struct { int id, ends; } res;
    res *res_open(int id);
    void res_close(res *r);
    int log_len(void);
    extern "Python" void on_close(int id);
    void res_close_calling(res *r);
""")
ffibuilder.set_source(
    "_tiny_gc_calls",
    """
    #include <stdlib.h>
    typedef struct { int id, ends; } res;
    static void on_close(int id);
    static int count;
    static res *res_open(int id)
    {
        res *r = (res *)malloc(sizeof(res));
        r->id = id;
        r->ends = 0;
        return r;
    }
    static void res_close(res *r) { count++; free(r); }
    static int log_len(void) { return count; }
    static void res_close_calling(res *r)
    {
        count++;
        on_close(r->id);
        free(r);
    }
    """,
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
