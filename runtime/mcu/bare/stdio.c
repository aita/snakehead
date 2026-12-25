// SPDX-License-Identifier: MIT
/*
 * The output half of <stdio.h> over snakehead_board_write, in place of newlib's (7 KB of code, and
 * a buffer in the C heap): stdout and stderr are the board's one output, unbuffered, and there are
 * no files. The board's own line buffer, if it has one, is what makes lines.
 *
 * The formats: d i u x X o p c s and %, with the flags - 0 + # and space, a width, a precision
 * and the lengths hh h l ll z t j L. A format this does not know (a float's: the runtime formats its
 * floats itself) is written as it stands, "%f", and its argument is taken.
 */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
/* newlib's three streams, which its stdout and stderr point at: here only their addresses are used */
#define __sf newlib_sf
#include <stdio.h>
#undef __sf
#include <string.h>

#include "../freertos/snakehead_freertos.h"

#undef putc
#undef putchar
#undef fflush
#undef ferror
#undef clearerr

const char __sf[3 * sizeof(FILE)] __attribute__((aligned(8))) = {0};

/* what newlib's exit() calls to flush: nothing is held back */
void (*__stdio_exit_handler)(void) = NULL;

int fflush(FILE *f) { return (void)f, 0; }
/* (a write to a board's output does not fail) */
int ferror(FILE *f) { return (void)f, 0; }
void clearerr(FILE *f) { (void)f; }

size_t fwrite(const void *p, size_t size, size_t n, FILE *f)
{
    (void)f;
    if (size != 0 && n != 0)
        snakehead_board_write((const char *)p, size * n);
    return size != 0 ? n : 0;
}

int fputs(const char *s, FILE *f)
{
    fwrite(s, 1, strlen(s), f);
    return 0;
}

int fputc(int c, FILE *f)
{
    const char b = (char)c;
    fwrite(&b, 1, 1, f);
    return (unsigned char)b;
}

int putc(int c, FILE *f) { return fputc(c, f); }
int putchar(int c) { return fputc(c, stdout); }

int puts(const char *s)
{
    fputs(s, stdout);
    return fputc('\n', stdout);
}

/* Where a format goes: a buffer (of `room` bytes left, one of them for the end), or the output. */
struct target {
    char *at;
    size_t room;
    int buffer;
    size_t count;
};

static void put(struct target *o, const char *p, size_t n)
{
    o->count += n;
    if (!o->buffer) {
        if (n != 0)
            snakehead_board_write(p, n);
        return;
    }
    for (; n != 0 && o->room > 1; n--, o->room--)
        *o->at++ = *p++;
}

static void fill(struct target *o, char c, int n)
{
    for (; n > 0; n--)
        put(o, &c, 1);
}

static int format(struct target *o, const char *f, va_list *a)
{
    for (;;) {
        const char *const plain = f;
        while (*f != 0 && *f != '%')
            f++;
        put(o, plain, (size_t)(f - plain));
        if (*f == 0)
            break;
        const char *const spec = f++;
        int left = 0, zero = 0, alternate = 0, width = 0, precision = -1;
        char sign = 0;
        for (;; f++) {
            if (*f == '-')
                left = 1;
            else if (*f == '0')
                zero = 1;
            else if (*f == '#')
                alternate = 1;
            else if (*f == '+' || (*f == ' ' && sign == 0))
                sign = *f;
            else if (*f != ' ')
                break;
        }
        if (*f == '*') {
            width = va_arg(*a, int);
            if (width < 0) {
                left = 1;
                width = -width;
            }
            f++;
        }
        for (; *f >= '0' && *f <= '9'; f++)
            width = 10 * width + (*f - '0');
        if (*f == '.') {
            precision = 0;
            if (*++f == '*') {
                precision = va_arg(*a, int);
                f++;
            }
            for (; *f >= '0' && *f <= '9'; f++)
                precision = 10 * precision + (*f - '0');
        }
        size_t bytes = sizeof(int);
        for (;; f++) {
            if (*f == 'l')
                bytes = bytes == sizeof(int) && f[-1] != 'l' ? sizeof(long) : sizeof(long long);
            else if (*f == 'z' || *f == 't')
                bytes = sizeof(size_t);
            else if (*f == 'j')
                bytes = sizeof(intmax_t);
            else if (*f == 'h')
                bytes = f[-1] == 'h' ? sizeof(char) : sizeof(short);
            else if (*f != 'L')
                break;
        }
        char digits[24];   /* 2**64 in octal: 22 */
        char *const end = digits + sizeof digits;
        const char *text = end;
        size_t n = 0;
        const char kind = *f;
        if (kind == 0)
            break;
        f++;
        if (kind == 's') {
            text = va_arg(*a, const char *);
            if (text == NULL)
                text = "(null)";
            n = precision >= 0 ? strnlen(text, (size_t)precision) : strlen(text);
            sign = 0;
        } else if (kind == 'c') {
            digits[0] = (char)va_arg(*a, int);
            text = digits;
            n = 1;
            sign = 0;
        } else if (kind == '%') {
            text = "%";
            n = 1;
            sign = 0;
        } else if (strchr("diuxXop", kind) != NULL) {
            const int is_signed = kind == 'd' || kind == 'i';
            const unsigned base = kind == 'x' || kind == 'X' || kind == 'p' ? 16 : kind == 'o' ? 8 : 10;
            uint64_t v;
            if (kind == 'p')
                v = (uintptr_t)va_arg(*a, void *);
            else if (bytes == sizeof(uint64_t))
                v = va_arg(*a, uint64_t);
            else {
                v = va_arg(*a, unsigned);   /* (an int, a long and a size_t are 32 bits here) */
                if (is_signed)
                    v = bytes == 1 ? (uint64_t)(int8_t)v : bytes == 2 ? (uint64_t)(int16_t)v : (uint64_t)(int32_t)v;
                else if (bytes < sizeof(int))
                    v &= bytes == 1 ? 0xffu : 0xffffu;
            }
            if (!is_signed)
                sign = 0;
            else if ((int64_t)v < 0) {
                sign = '-';
                v = 0 - v;
            }
            char *p = end;
            /* (a pointer: GCC 13 with -fsanitize=undefined reads a wrong character of the chosen literal itself) */
            const char *const figures = kind == 'X' ? "0123456789ABCDEF" : "0123456789abcdef";
            for (; v != 0 || (p == end && precision != 0); v /= base)
                *--p = figures[v % base];
            text = p;
            n = (size_t)(end - p);
            const char *const prefix = kind == 'p' || (alternate && base == 16 && n != 0 && *p != '0') ? kind == 'X' ? "0X" : "0x" : "";
            const int before = (sign != 0) + (int)strlen(prefix);
            /* the zeros before the digits: up to the precision, or to the width */
            int zeros = precision > (int)n ? precision - (int)n : 0;
            if (zero && !left && precision < 0 && width > (int)n + before)
                zeros = width - (int)n - before;
            if (alternate && kind == 'o' && zeros == 0 && (n == 0 || *p != '0'))
                zeros = 1;
            const int all = (int)n + zeros + before;
            if (!left)
                fill(o, ' ', width - all);
            if (sign != 0)
                put(o, &sign, 1);
            put(o, prefix, strlen(prefix));
            fill(o, '0', zeros);
            put(o, text, n);
            if (left)
                fill(o, ' ', width - all);
            continue;
        } else {
            if (strchr("fFeEgGaA", kind) != NULL) {
                if (f[-2] == 'L')
                    (void)va_arg(*a, long double);
                else
                    (void)va_arg(*a, double);
            }
            text = spec;
            n = (size_t)(f - spec);
            width = 0;
        }
        if (!left)
            fill(o, ' ', width - (int)n);
        put(o, text, n);
        if (left)
            fill(o, ' ', width - (int)n);
    }
    if (o->buffer && o->room != 0)
        *o->at = 0;
    return (int)o->count;
}

int vsnprintf(char *out, size_t size, const char *f, va_list args)
{
    struct target o = {out, size, 1, 0};
    va_list a;
    va_copy(a, args);
    const int n = format(&o, f, &a);
    va_end(a);
    return n;
}

int vfprintf(FILE *to, const char *f, va_list args)
{
    struct target o = {NULL, 0, 0, 0};
    (void)to;
    va_list a;
    va_copy(a, args);
    const int n = format(&o, f, &a);
    va_end(a);
    return n;
}

int vsprintf(char *out, const char *f, va_list a) { return vsnprintf(out, (size_t)INT32_MAX, f, a); }
int vprintf(const char *f, va_list a) { return vfprintf(stdout, f, a); }

#define FORWARD(call)                                                                              \
    va_list a;                                                                                     \
    va_start(a, f);                                                                                \
    const int n = call;                                                                            \
    va_end(a);                                                                                     \
    return n

int snprintf(char *out, size_t size, const char *f, ...) { FORWARD(vsnprintf(out, size, f, a)); }
int sprintf(char *out, const char *f, ...) { FORWARD(vsprintf(out, f, a)); }
int fprintf(FILE *to, const char *f, ...) { FORWARD(vfprintf(to, f, a)); }
int printf(const char *f, ...) { FORWARD(vfprintf(stdout, f, a)); }
/* (newlib's names for a call without a float, which GCC for ARM writes) */
int fiprintf(FILE *to, const char *f, ...) { FORWARD(vfprintf(to, f, a)); }
int iprintf(const char *f, ...) { FORWARD(vfprintf(stdout, f, a)); }
int siprintf(char *out, const char *f, ...) { FORWARD(vsprintf(out, f, a)); }
int sniprintf(char *out, size_t size, const char *f, ...) { FORWARD(vsnprintf(out, size, f, a)); }
