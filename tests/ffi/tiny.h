/* A tiny C library for snakehead.ffi's tests (tests/ffi_test.py builds it from tiny.c): one
   function per scalar C type of tier 1's first step. tiny_build.py's cdef declares them, and the
   C of the module it generates includes this header. */
#ifndef TINY_H
#define TINY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) && defined(TINY_BUILD)
#define TINY_API __declspec(dllexport)
#elif defined(_WIN32)
#define TINY_API __declspec(dllimport)
#elif defined(__GNUC__)
#define TINY_API __attribute__((visibility("default")))
#else
#define TINY_API
#endif

TINY_API int8_t tiny_add_i8(int8_t a, int8_t b);
TINY_API uint8_t tiny_add_u8(uint8_t a, uint8_t b);
TINY_API int16_t tiny_add_i16(int16_t a, int16_t b);
TINY_API uint16_t tiny_add_u16(uint16_t a, uint16_t b);
TINY_API int32_t tiny_add_i32(int32_t a, int32_t b);
TINY_API uint32_t tiny_add_u32(uint32_t a, uint32_t b);
TINY_API int64_t tiny_add_i64(int64_t a, int64_t b);
TINY_API uint64_t tiny_mul_u64(uint64_t a, uint64_t b);
TINY_API uint64_t tiny_u64_max(void);
TINY_API size_t tiny_twice(size_t n);
TINY_API ptrdiff_t tiny_negate(ptrdiff_t n);
TINY_API unsigned int tiny_uint(unsigned int n);
TINY_API unsigned long tiny_ulong(unsigned long n);
TINY_API short tiny_short(short n);
TINY_API signed char tiny_schar(signed char n);
TINY_API float tiny_half(float x);
TINY_API double tiny_mix(int a, double b, long long c);
TINY_API bool tiny_not(bool b);
TINY_API void tiny_store(int v);
TINY_API int tiny_load(void);

/* declared, not defined: tiny.c leaves it out (missing_build.py, missing.py) */
TINY_API int tiny_absent(void);

typedef uint32_t tiny_flags;
TINY_API tiny_flags tiny_flip(tiny_flags f);

/* char and pointers (pointers_build.py) */
TINY_API char tiny_upper(char c);
TINY_API int64_t tiny_sum(const int32_t *xs, size_t n);
TINY_API void tiny_fill(int32_t *xs, size_t n, int32_t first);
TINY_API const char *tiny_greeting(void);
TINY_API char *tiny_find(const char *s, char c);
TINY_API size_t tiny_reverse(char *s);
TINY_API uint32_t tiny_checksum(const unsigned char *p, size_t n);
TINY_API void *tiny_same(void *p);
TINY_API double *tiny_table(void);
TINY_API int tiny_split(const char *s, char sep, const char **parts, int max);

/* an opaque struct, which only the library makes */
typedef struct tiny_box tiny_box;
TINY_API tiny_box *tiny_box_new(int value);
TINY_API int tiny_box_get(const tiny_box *b);
TINY_API void tiny_box_free(tiny_box *b);

/* structs and unions (structs_build.py) */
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
struct tiny_stat { char hidden; long long size; double also_hidden; };
typedef struct { unsigned char r, g, b; } tiny_rgb;

TINY_API tiny_point tiny_point_make(int x, int y);
TINY_API int tiny_point_sum(tiny_point p);
TINY_API void tiny_point_move(tiny_point *p, int dx, int dy);
TINY_API int tiny_point_chain(const tiny_point *p);
TINY_API void tiny_rect_init(tiny_rect *r);
TINY_API tiny_rect *tiny_rect_shared(void);
TINY_API int tiny_stat_get(const char *path, struct tiny_stat *out);

/* callbacks (callbacks_build.py) */
typedef int (*tiny_visit)(int value, void *data);
TINY_API int tiny_each(int n, tiny_visit visit, void *data);
TINY_API void tiny_sort(int *xs, size_t n, int (*compare)(const int *, const int *));

#endif
