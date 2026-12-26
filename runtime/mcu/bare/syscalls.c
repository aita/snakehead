// SPDX-License-Identifier: MIT
// newlib's system calls on a machine without an operating system: the C heap between the linker
// script's __heap_start and __heap_end, and output to snakehead_board_write. The names with an
// underscore are newlib's for arm-none-eabi; its MIPS port calls them without (the aliases).
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/time.h>

#include "snakehead_bare.h"

/* what the compiler's start files give, which these boards link without */
void *__dso_handle = 0;
void _init(void) {}
void _fini(void) {}

#if defined(__arm__)
/* newlib's setjmp names the unwinder's routine in its table, which would link 5 KB of an unwinder
   that nothing calls: no C++ exception is thrown here (-fno-exceptions). */
int __aeabi_unwind_cpp_pr0(void) { return 9; /* _URC_FAILURE */ }
#endif

uint8_t *snakehead_heap_top = __heap_start;
uint8_t *snakehead_heap_end = __heap_end;

void *_sbrk(ptrdiff_t incr)
{
    uint8_t *prev = snakehead_heap_top;
    if (incr > snakehead_heap_end - prev) {
        errno = ENOMEM;
        return (void *)-1;
    }
    snakehead_heap_top += incr;
    return prev;
}

int _write(int fd, const char *buf, int n)
{
    (void)fd;
    snakehead_board_write(buf, (size_t)n);
    return n;
}

int _read(int fd, char *buf, int n) { return (void)fd, (void)buf, (void)n, 0; }
int _close(int fd) { return (void)fd, -1; }
int _fstat(int fd, struct stat *st) { return (void)fd, st->st_mode = S_IFCHR, 0; }
int _isatty(int fd) { return (void)fd, 1; }
off_t _lseek(int fd, off_t off, int whence) { return (void)fd, (void)off, (void)whence, 0; }
int _getpid(void) { return 1; }
int _kill(int pid, int sig) { return (void)pid, (void)sig, errno = EINVAL, -1; }

void _exit(int status)
{
    snakehead_board_exit(status);
    for (;;) {
    }
}

int _gettimeofday(struct timeval *tv, void *tz)
{
    /* the time since the start */
    const uint64_t us = snakehead_board_micros();
    (void)tz;
    if (tv != 0) {
        tv->tv_sec = (time_t)(us / 1000000u);
        tv->tv_usec = (suseconds_t)(us % 1000000u);
    }
    return 0;
}

#if defined(__mips__)
void *sbrk(ptrdiff_t incr) __attribute__((alias("_sbrk")));
int write(int fd, const char *buf, int n) __attribute__((alias("_write")));
int read(int fd, char *buf, int n) __attribute__((alias("_read")));
int close(int fd) __attribute__((alias("_close")));
int fstat(int fd, struct stat *st) __attribute__((alias("_fstat")));
int isatty(int fd) __attribute__((alias("_isatty")));
off_t lseek(int fd, off_t off, int whence) __attribute__((alias("_lseek")));
int getpid(void) __attribute__((alias("_getpid")));
int kill(int pid, int sig) __attribute__((alias("_kill")));
int gettimeofday(struct timeval *tv, void *tz) __attribute__((alias("_gettimeofday")));
#endif
