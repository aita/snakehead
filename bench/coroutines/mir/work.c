/* work.mir's functions in C, for clang and Binaryen's asyncify; and coroutines over asyncify, inside the module. */
typedef long long i64;
#ifdef ASYNCIFY
#define A(name) __attribute__((import_module("asyncify"), import_name(#name)))
A(start_unwind) void start_unwind(void *);
A(stop_unwind) void stop_unwind(void);
A(start_rewind) void start_rewind(void *);
A(stop_rewind) void stop_rewind(void);
struct Area { void *at, *end; char room[1 << 16]; };
static struct Area area;
static i64 passed;
static int state;  /* 1: going back in */
__attribute__((noinline)) i64 co_suspend(i64 v)
{
    if (state == 1) {
        state = 0;
        stop_rewind();
        return passed;
    }
    passed = v;
    area.at = area.room;
    start_unwind(&area);
    return 0;
}
#else
__attribute__((import_module("env"), import_name("co_suspend"))) i64 co_suspend(i64 v);
#endif
#define EX(name) __attribute__((export_name(#name), noinline))
static volatile unsigned char stop_there;
EX(set_stop) void set_stop(int x) { stop_there = x; }
static __attribute__((noinline)) i64 leaf(i64 v) { return stop_there ? co_suspend(v) : v + 1; }
EX(fib) i64 fib(int n) { return n < 2 ? leaf(n) : fib(n - 1) + fib(n - 2); }
EX(mixed) double mixed(int n)
{
    double a = 0, b = 1;
    i64 c = 0;
    for (int i = 0; i < n; i++) {
        i64 r = leaf(c);
        b *= 0.999;
        a = a + (double)r + b;
        c = r & 1023;
    }
    return a;
}
EX(looped) i64 looped(int rounds, int d)
{
    if (d != 0) {   /* (the read behind the call keeps it a call: clang made a loop of it) */
        i64 r = looped(rounds, d - 1);
        return r + 1 + (stop_there & 2);
    }
    i64 s = 0;
    for (int i = 0; i < rounds; i++)
        s += co_suspend(i);
    return s;
}
#ifdef ASYNCIFY
/* (not instrumented: asyncify-removelist) */
EX(rounds) i64 rounds(int n, int d)
{
    i64 s = 0;
    area.end = area.room + sizeof area.room;
    looped(1 << 30, d);
    stop_unwind();
    for (int i = 0; i < n; i++) {
        s += passed;
        passed = 1;
        state = 1;
        start_rewind(&area);
        looped(1 << 30, d);
        stop_unwind();
    }
    return s;
}
EX(area_used) int area_used(void) { return (int)((char *)area.at - area.room); }
#endif
