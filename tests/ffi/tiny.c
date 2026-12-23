/* A tiny C library for snakehead.ffi's tests (tests/ffi_test.py builds it): one function per
   scalar C type of tier 1's first step (tiny.h), each exact in its own type (the wrapping is done
   in unsigned arithmetic, which C defines). tiny_absent is declared in tiny.h and left out here. */
#define TINY_BUILD
#include "tiny.h"

#include <stdlib.h>
#include <string.h>

static int stored;

int8_t tiny_add_i8(int8_t a, int8_t b) { return (int8_t)(uint8_t)((uint8_t)a + (uint8_t)b); }
uint8_t tiny_add_u8(uint8_t a, uint8_t b) { return (uint8_t)(a + b); }
int16_t tiny_add_i16(int16_t a, int16_t b) { return (int16_t)(uint16_t)((uint16_t)a + (uint16_t)b); }
uint16_t tiny_add_u16(uint16_t a, uint16_t b) { return (uint16_t)(a + b); }
int32_t tiny_add_i32(int32_t a, int32_t b) { return (int32_t)((uint32_t)a + (uint32_t)b); }
uint32_t tiny_add_u32(uint32_t a, uint32_t b) { return a + b; }
int64_t tiny_add_i64(int64_t a, int64_t b) { return (int64_t)((uint64_t)a + (uint64_t)b); }
uint64_t tiny_mul_u64(uint64_t a, uint64_t b) { return a * b; }
uint64_t tiny_u64_max(void) { return UINT64_MAX; }
size_t tiny_twice(size_t n) { return n * 2; }
ptrdiff_t tiny_negate(ptrdiff_t n) { return (ptrdiff_t)(0 - (size_t)n); }
unsigned int tiny_uint(unsigned int n) { return n; }
unsigned long tiny_ulong(unsigned long n) { return n; }
short tiny_short(short n) { return n; }
signed char tiny_schar(signed char n) { return n; }
float tiny_half(float x) { return x / 2.0f; }
double tiny_mix(int a, double b, long long c) { return (double)a * b + (double)c; }
bool tiny_not(bool b) { return !b; }
void tiny_store(int v) { stored = v; }
int tiny_load(void) { return stored; }
tiny_flags tiny_flip(tiny_flags f) { return ~f; }

char tiny_upper(char c) { return c >= 'a' && c <= 'z' ? (char)(c - 'a' + 'A') : c; }
int64_t tiny_sum(const int32_t *xs, size_t n)
{
    int64_t s = 0;
    for (size_t i = 0; i < n; i++)
        s += xs[i];
    return s;
}
void tiny_fill(int32_t *xs, size_t n, int32_t first)
{
    for (size_t i = 0; i < n; i++)
        xs[i] = first + (int32_t)i;
}
const char *tiny_greeting(void) { return "hello from C"; }
char *tiny_find(const char *s, char c) { return strchr(s, c); }
size_t tiny_reverse(char *s)
{
    size_t n = strlen(s);
    for (size_t i = 0; i < n / 2; i++) {
        char t = s[i];
        s[i] = s[n - 1 - i];
        s[n - 1 - i] = t;
    }
    return n;
}
uint32_t tiny_checksum(const unsigned char *p, size_t n)
{
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++)
        h = (h ^ p[i]) * 16777619u;
    return h;
}
void *tiny_same(void *p) { return p; }
double *tiny_table(void)
{
    static double table[4] = {0.5, 1.5, 2.5, 3.5};
    return table;
}
int tiny_split(const char *s, char sep, const char **parts, int max)
{
    int n = 0;
    while (s != NULL && n < max) {
        parts[n++] = s;
        s = strchr(s, sep);
        if (s != NULL)
            s++;
    }
    return n;
}

struct tiny_box { int value; };
tiny_box *tiny_box_new(int value)
{
    tiny_box *b = malloc(sizeof *b);
    if (b != NULL)
        b->value = value;
    return b;
}
int tiny_box_get(const tiny_box *b) { return b->value; }
void tiny_box_free(tiny_box *b) { free(b); }

tiny_point tiny_point_make(int x, int y)
{
    tiny_point p;
    memset(&p, 0, sizeof p);
    p.x = x;
    p.y = y;
    p.weight = x * 0.5;
    p.label = "made";
    return p;
}
int tiny_point_sum(tiny_point p) { p.x += p.y; return p.x; }
void tiny_point_move(tiny_point *p, int dx, int dy)
{
    p->history[2] = p->history[1];
    p->history[1] = p->history[0];
    p->history[0] = p->x;
    p->x += dx;
    p->y += dy;
}
int tiny_point_chain(const tiny_point *p)
{
    int n = 0;
    for (; p != NULL; p = p->next)
        n = n * 10 + p->x;
    return n;
}
void tiny_rect_init(tiny_rect *r)
{
    memset(r, 0, sizeof *r);
    r->lo = tiny_point_make(1, 2);
    r->hi = tiny_point_make(3, 4);
    r->cells[1][2] = 12;
    r->corners[1] = &r->hi;
}
tiny_rect *tiny_rect_shared(void)
{
    static tiny_rect r;
    return &r;
}
int tiny_stat_get(const char *path, struct tiny_stat *out)
{
    out->size = (long long)strlen(path) * 1000;
    return path[0] == '/' ? 0 : -1;
}

int tiny_each(int n, tiny_visit visit, void *data)
{
    int total = 0;
    for (int i = 0; i < n; i++)
        total += visit(i, data);
    return total;
}
void tiny_sort(int *xs, size_t n, int (*compare)(const int *, const int *))
{
    for (size_t i = 1; i < n; i++)
        for (size_t j = i; j > 0 && compare(&xs[j - 1], &xs[j]) > 0; j--) {
            int t = xs[j];
            xs[j] = xs[j - 1];
            xs[j - 1] = t;
        }
}
