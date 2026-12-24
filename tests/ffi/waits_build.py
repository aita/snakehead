"""Calls of C that take long, as a cffi module, _tiny_waits (tests/ffi/waits_threads.py): one that ends only
when other threads have called it too, one that reads its arguments late, and one that calls the program."""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef struct { long long a, b, c; } late;
    void meet(int n);
    int late_sum(const int *xs, int n, int rounds);
    int late_text(const char *s, char c, int rounds);
    late late_struct(late *p, int rounds);
    extern "Python" int on_step(int i, const int *x);
    int each(int n);
    int each_then_meet(int n, int others);
""")
ffibuilder.set_source(
    "_tiny_waits",
    """
    #include <string.h>
    #if defined(_WIN32)
    #define WIN32_LEAN_AND_MEAN
    #include <windows.h>
    static void nap(void) { Sleep(1); }
    static volatile LONG here;
    static long arrive(void) { return InterlockedIncrement(&here); }
    static long arrived(void) { return InterlockedCompareExchange(&here, 0, 0); }
    #else
    #include <time.h>
    static void nap(void) { struct timespec t = {0, 1000000}; nanosleep(&t, NULL); }
    static long here;
    static long arrive(void) { return __atomic_add_fetch(&here, 1, __ATOMIC_SEQ_CST); }
    static long arrived(void) { return __atomic_load_n(&here, __ATOMIC_SEQ_CST); }
    #endif
    typedef struct { long long a, b, c; } late;
    /* until n calls of it were made in all */
    static void meet(int n)
    {
        arrive();
        while (arrived() < n)
            nap();
    }
    static void rest(int rounds) { while (rounds-- > 0) nap(); }
    static int late_sum(const int *xs, int n, int rounds)
    {
        int i, sum = 0;
        rest(rounds);
        for (i = 0; i < n; i++)
            sum += xs[i];
        return sum;
    }
    static int late_text(const char *s, char c, int rounds)
    {
        int n = 0;
        rest(rounds);
        for (; *s != 0; s++)
            n += *s == c;
        return n;
    }
    static late late_struct(late *p, int rounds)
    {
        late r;
        rest(rounds);
        r.a = p->a + 1;
        r.b = p->b + 1;
        r.c = p->c + 1;
        return r;
    }
    static int on_step(int i, const int *x);
    static int each(int n)
    {
        int i, sum = 0;
        for (i = 0; i < n; i++) {
            int x = i * i;
            sum += on_step(i, &x);
        }
        return sum;
    }
    static int each_then_meet(int n, int others)
    {
        int sum = each(n);
        meet(others);
        return sum + each(n);
    }
    """,
)

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
