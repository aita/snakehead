"""Objects of C that a destructor ends (ffi.gc) as a cffi module, _tiny_gc (tests/ffi/destructors.py), which
logs what it ends."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef struct { int id, ends; } res;
    res *res_open(int id);
    void res_close(res *r);
    int res_close_int(res *r);
    res *res_close_pointer(res *r);
    void res_fini(res *r);
    void any_close(void *p);
    void ints_close(int *xs);
    void two_args(res *r, int x);
    int log_len(void);
    int log_at(int i);
    void log_clear(void);
    int log_sum(void);
""")
ffibuilder.set_source(
    "_tiny_gc",
    """
    #include <stdlib.h>
    #include <string.h>
    typedef struct { int id, ends; } res;
    static volatile long log_count, log_total;
    static int log_ids[256];
    static void note(int id)
    {
    #if defined(_MSC_VER) && !defined(__clang__)
        extern long _InterlockedExchangeAdd(long volatile *, long);
        long k = _InterlockedExchangeAdd(&log_count, 1);
        _InterlockedExchangeAdd(&log_total, id);
    #else
        long k = __atomic_fetch_add(&log_count, 1, __ATOMIC_SEQ_CST);
        __atomic_fetch_add(&log_total, id, __ATOMIC_SEQ_CST);
    #endif
        if (k < 256)
            log_ids[k] = id;
    }
    static res *res_open(int id)
    {
        res *r = (res *)malloc(sizeof(res));
        r->id = id;
        r->ends = 0;
        return r;
    }
    static void res_close(res *r) { note(r != NULL ? r->id : -1); }
    static int res_close_int(res *r) { note(r->id); return 5; }
    static res *res_close_pointer(res *r) { note(r->id); return r; }
    static void res_fini(res *r) { note(r->id); r->ends++; memset(&r->id, 0x55, sizeof r->id); }
    static void any_close(void *p) { note(p != NULL ? 1000 : -2); }
    static void ints_close(int *xs) { note(xs[0]); }
    static void two_args(res *r, int x) { note(r->id + x); }
    static int log_len(void) { return (int)log_count; }
    static int log_at(int i) { return log_ids[i]; }
    static void log_clear(void) { log_count = log_total = 0; }
    static int log_sum(void) { return (int)log_total; }
    """,
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
