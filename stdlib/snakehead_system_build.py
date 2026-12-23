# SPDX-License-Identifier: MIT
"""snakehead_system: the C functions of the system that io and os call (docs/design/files.md), a cffi build
file that the compiler reads (docs/hosts.md, "snakehead.ffi").

The one layer of the standard library that calls the system. Every function is a few lines over the
C library or Win32, with what differs between systems inside it:

- a result below zero is an error: -errno, or -(65536 + GetLastError()) of a Win32 function. An error
  is given with the result, so that nothing between the two can change errno;
- a call that a signal interrupted gives -EINTR: the caller passes a safe point, where a Ctrl+C
  raises KeyboardInterrupt, and calls again (PEP 475);
- a path is UTF-8 on POSIX, and on Windows, where it becomes the UTF-16 of the wide functions, UTF-8
  in which a lone surrogate is three bytes ("surrogatepass");
- bytes a function gives are in a buffer of the thread's, sys_data(), until its next call.

A sys_file is what one open file keeps outside the collector's heap: its descriptor and the bytes
written to it that the system has not got yet. A finalizer may not read another object, so they
cannot be in one. The files still open when the program ends are flushed then.
"""

from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    typedef struct sys_file sys_file;

    const char *sys_data(void);
    int64_t sys_strerror(int64_t code);
    int64_t sys_is_windows(void);
    int64_t sys_utf8_whole(const char *data, int64_t n);

    int64_t sys_open(const char *path, int64_t flags);
    int64_t sys_check(int64_t fd);
    int64_t sys_close(int64_t fd);
    int64_t sys_size_left(int64_t fd);
    int64_t sys_isatty(int64_t fd);
    int64_t sys_read(int64_t fd, int64_t n, int64_t waits);
    int64_t sys_seek(int64_t fd, int64_t offset, int64_t whence);
    int64_t sys_truncate(int64_t fd, int64_t size);

    sys_file *file_new(int64_t fd, int64_t closefd);
    void file_free(sys_file *f);
    int64_t file_crowded(void);
    int64_t file_buffer(sys_file *f, int64_t size);
    int64_t file_pending(sys_file *f);
    int64_t file_put(sys_file *f, const char *data, int64_t start, int64_t n);
    int64_t file_write(sys_file *f, const char *data, int64_t start, int64_t n);
    int64_t file_flush(sys_file *f);
    int64_t file_close(sys_file *f);
""")
ffibuilder.set_source("snakehead_system", r"""
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <wchar.h>
#define SYS_THREAD __declspec(thread)
#else
#include <poll.h>
#include <pthread.h>
#include <unistd.h>
#define SYS_THREAD _Thread_local
#endif

enum { SYS_READ = 1, SYS_WRITE = 2, SYS_CREATE = 4, SYS_EXCL = 8, SYS_TRUNC = 16, SYS_APPEND = 32 };

/* -- the thread's buffer ------------------------------------------------------------- */

static SYS_THREAD char *sys_bytes;
static SYS_THREAD size_t sys_capacity;

/* Room for n bytes and a NUL; a large buffer is not kept for small calls */
static char *sys_room(size_t n)
{
    if (sys_bytes == NULL || sys_capacity < n + 1 || (sys_capacity > ((size_t)1 << 20) && n < sys_capacity / 4)) {
        free(sys_bytes);
        sys_capacity = n + 1 < 4096 ? 4096 : n + 1;
        sys_bytes = (char *)malloc(sys_capacity);
        if (sys_bytes == NULL)
            sys_capacity = 0;
    }
    return sys_bytes;
}

static const char *sys_data(void) { return sys_bytes; }

static int64_t sys_error(void) { return -(int64_t)(errno != 0 ? errno : EIO); }

static int64_t sys_is_windows(void)
{
#if defined(_WIN32)
    return 1;
#else
    return 0;
#endif
}

/* How many of the n bytes are whole characters of UTF-8, or bytes that are none: all but the start
   of a character that the next bytes may complete */
static int64_t sys_utf8_whole(const char *data, int64_t n)
{
    const unsigned char *p = (const unsigned char *)data;
    int64_t i = n - 1, have, need;
    while (i >= 0 && n - i < 4 && (p[i] & 0xC0) == 0x80)
        i--;
    if (i < 0)
        return n;
    have = n - i;
    need = p[i] >= 0xC2 && p[i] <= 0xDF ? 2 : p[i] >= 0xE0 && p[i] <= 0xEF ? 3 : p[i] >= 0xF0 && p[i] <= 0xF4 ? 4 : 1;
    if (have >= need)
        return n;
    if (have > 1 && ((p[i] == 0xE0 && p[i + 1] < 0xA0) || (p[i] == 0xED && p[i + 1] > 0x9F)
                     || (p[i] == 0xF0 && p[i + 1] < 0x90) || (p[i] == 0xF4 && p[i + 1] > 0x8F)))
        return n;   /* (no character starts so) */
    return i;
}

/* -- text of Windows ------------------------------------------------------------------ */

#if defined(_WIN32)
/* UTF-8 in which a surrogate may be alone, to UTF-16: malloc's */
static wchar_t *sys_wide(const char *s)
{
    size_t n = strlen(s), i = 0, k = 0;
    wchar_t *w = (wchar_t *)malloc((n + 1) * sizeof(wchar_t));
    if (w == NULL) {
        errno = ENOMEM;
        return NULL;
    }
    while (i < n) {
        const unsigned char *p = (const unsigned char *)s + i;
        uint32_t c = p[0];
        if (c < 0x80) i += 1;
        else if (c < 0xE0) { c = (c & 0x1Fu) << 6 | (p[1] & 0x3Fu); i += 2; }
        else if (c < 0xF0) { c = (c & 0x0Fu) << 12 | (p[1] & 0x3Fu) << 6 | (p[2] & 0x3Fu); i += 3; }
        else { c = (c & 0x07u) << 18 | (p[1] & 0x3Fu) << 12 | (p[2] & 0x3Fu) << 6 | (p[3] & 0x3Fu); i += 4; }
        if (c >= 0x10000) {
            w[k++] = (wchar_t)(0xD800 + ((c - 0x10000) >> 10));
            w[k++] = (wchar_t)(0xDC00 + ((c - 0x10000) & 0x3FF));
        }
        else
            w[k++] = (wchar_t)c;
    }
    w[k] = 0;
    return w;
}

/* and back, into the thread's buffer: its length, or an error */
static int64_t sys_narrow(const wchar_t *w, size_t n)
{
    size_t i, k = 0;
    unsigned char *out = (unsigned char *)sys_room(n * 3);
    if (out == NULL)
        return -ENOMEM;
    for (i = 0; i < n; i++) {
        uint32_t c = (uint32_t)w[i];
        if (c >= 0xD800 && c < 0xDC00 && i + 1 < n && w[i + 1] >= 0xDC00 && w[i + 1] < 0xE000)
            c = 0x10000 + ((c - 0xD800) << 10) + ((uint32_t)w[++i] - 0xDC00);
        if (c < 0x80) out[k++] = (unsigned char)c;
        else if (c < 0x800) { out[k++] = (unsigned char)(0xC0 | c >> 6); out[k++] = (unsigned char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) {
            out[k++] = (unsigned char)(0xE0 | c >> 12); out[k++] = (unsigned char)(0x80 | (c >> 6 & 0x3F));
            out[k++] = (unsigned char)(0x80 | (c & 0x3F));
        }
        else {
            out[k++] = (unsigned char)(0xF0 | c >> 18); out[k++] = (unsigned char)(0x80 | (c >> 12 & 0x3F));
            out[k++] = (unsigned char)(0x80 | (c >> 6 & 0x3F)); out[k++] = (unsigned char)(0x80 | (c & 0x3F));
        }
    }
    return (int64_t)k;
}

/* The C runtime stops the program for a descriptor it does not know, unless told otherwise: then
   the call gives EBADF, as elsewhere */
static void sys_no_report(const wchar_t *a, const wchar_t *b, const wchar_t *c, unsigned d, uintptr_t e)
{
    (void)a; (void)b; (void)c; (void)d; (void)e;
}
#define SYS_QUIET(call) do { \
        _invalid_parameter_handler before = _set_thread_local_invalid_parameter_handler(sys_no_report); \
        call; \
        _set_thread_local_invalid_parameter_handler(before); \
    } while (0)
#else
#define SYS_QUIET(call) do { call; } while (0)
#endif

/* The text of an error a function gave (its negative result), in the thread's buffer */
static int64_t sys_strerror(int64_t code)
{
    const char *text;
    size_t n;
#if defined(_WIN32)
    if (code <= -65536) {
        wchar_t w[1024];
        DWORD k = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, NULL, (DWORD)(-code - 65536),
                                 MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT), w, 1024, NULL);
        while (k > 0 && (w[k - 1] <= L' ' || w[k - 1] == L'.'))   /* (as CPython strips it) */
            k--;
        if (k > 0)
            return sys_narrow(w, k);
        n = (size_t)sprintf(sys_room(64), "Windows Error 0x%x", (unsigned)(-code - 65536));
        return (int64_t)n;
    }
#endif
    text = strerror((int)-code);
    n = strlen(text);
    if (sys_room(n) == NULL)
        return 0;
    memcpy(sys_bytes, text, n);
    return (int64_t)n;
}

/* -- descriptors ---------------------------------------------------------------------- */

static int64_t sys_open(const char *path, int64_t flags)
{
    int fd, f = (flags & SYS_READ) && (flags & SYS_WRITE) ? O_RDWR : (flags & SYS_WRITE) ? O_WRONLY : O_RDONLY;
    if (flags & SYS_CREATE) f |= O_CREAT;
    if (flags & SYS_EXCL) f |= O_EXCL;
    if (flags & SYS_TRUNC) f |= O_TRUNC;
    if (flags & SYS_APPEND) f |= O_APPEND;
#if defined(_WIN32)
    {
        wchar_t *w = sys_wide(path);
        if (w == NULL)
            return sys_error();
        errno = 0;
        fd = _wopen(w, f | _O_BINARY | _O_NOINHERIT, _S_IREAD | _S_IWRITE);
        free(w);
    }
#else
    fd = open(path, f | O_CLOEXEC, 0666);
#endif
    return fd < 0 ? sys_error() : fd;
}

/* Whether fd is a descriptor a file may have: EBADF, or EISDIR of a directory; 0 for a file on a
   disk, 1 for one whose read may wait for another program or a person */
static int64_t sys_check(int64_t fd)
{
#if defined(_WIN32)
    struct _stat64 st;
    int r = 0;
    SYS_QUIET(r = _fstat64((int)fd, &st));
    if (r < 0)
        return sys_error();
    return (st.st_mode & _S_IFMT) != _S_IFREG;
#else
    struct stat st;
    if (fstat((int)fd, &st) < 0)
        return sys_error();
    if (S_ISDIR(st.st_mode))
        return -EISDIR;
    return !S_ISREG(st.st_mode);
#endif
}

static int64_t sys_seek(int64_t fd, int64_t offset, int64_t whence)
{
    int64_t r = -1;
#if defined(_WIN32)
    SYS_QUIET(r = _lseeki64((int)fd, offset, (int)whence));
#else
    r = (int64_t)lseek((int)fd, (off_t)offset, (int)whence);
#endif
    return r < 0 ? sys_error() : r;
}

/* How many bytes a file has after its position, 0 where it cannot say */
static int64_t sys_size_left(int64_t fd)
{
    int64_t at = sys_seek(fd, 0, SEEK_CUR), size = 0;
#if defined(_WIN32)
    struct _stat64 st;
    int r = 0;
    SYS_QUIET(r = _fstat64((int)fd, &st));
#else
    struct stat st;
    int r = fstat((int)fd, &st);
#endif
    if (r == 0)
        size = (int64_t)st.st_size;
    return at >= 0 && size > at ? size - at : 0;
}

static int64_t sys_isatty(int64_t fd)
{
    int r = 0;
#if defined(_WIN32)
    SYS_QUIET(r = _isatty((int)fd));
#else
    r = isatty((int)fd);
#endif
    return r != 0;
}

/* Up to n bytes into the thread's buffer: how many, 0 at the end. [waits]: sys_check's; a Ctrl+C
   interrupts the wait (the program's handler restarts other calls, but never a poll()). */
static int64_t sys_read(int64_t fd, int64_t n, int64_t waits)
{
    int64_t r = -1;
    if (n > INT_MAX)
        n = INT_MAX;
    if (sys_room((size_t)n) == NULL)
        return -ENOMEM;
#if defined(_WIN32)
    SetLastError(0);
    SYS_QUIET(r = _read((int)fd, sys_bytes, (unsigned)n));
    if (waits && r <= 0 && GetLastError() == ERROR_OPERATION_ABORTED) {
        Sleep(50);   /* (the console's handler runs on a thread of its own) */
        return -EINTR;
    }
#else
    if (waits) {
        struct pollfd p;
        p.fd = (int)fd;
        p.events = POLLIN;
        p.revents = 0;
        if (poll(&p, 1, -1) < 0 && errno == EINTR)
            return -EINTR;
    }
    r = (int64_t)read((int)fd, sys_bytes, (size_t)n);
#endif
    return r < 0 ? sys_error() : r;
}

static int64_t sys_write(int64_t fd, const char *p, int64_t n)
{
    int64_t r = -1;
    if (n > INT_MAX)
        n = INT_MAX;
#if defined(_WIN32)
    SYS_QUIET(r = _write((int)fd, p, (unsigned)n));
#else
    r = (int64_t)write((int)fd, p, (size_t)n);
#endif
    return r < 0 ? sys_error() : r;
}

static int64_t sys_truncate(int64_t fd, int64_t size)
{
#if defined(_WIN32)
    errno_t r = 0;
    SYS_QUIET(r = _chsize_s((int)fd, size));
    return -(int64_t)r;
#else
    return ftruncate((int)fd, (off_t)size) < 0 ? sys_error() : 0;
#endif
}

static int64_t sys_close(int64_t fd)
{
    int r = 0;
#if defined(_WIN32)
    SYS_QUIET(r = _close((int)fd));
#else
    r = close((int)fd);
    if (r < 0 && errno == EINTR)   /* closed all the same: not to be called again */
        r = 0;
#endif
    return r < 0 ? sys_error() : 0;
}

/* -- open files ----------------------------------------------------------------------- */

typedef struct sys_file sys_file;
struct sys_file {
    int64_t fd;          /* -1 once closed */
    int closefd;
    char *out;           /* the bytes not written yet: out[from .. used) */
    int64_t from, used, size;
    sys_file *prev, *next;
};

/* The open files, for the program's end. Under a lock: heaps of two threads may each run a finalizer. */
static sys_file *sys_files;
#if defined(_WIN32)
static SRWLOCK sys_lock = SRWLOCK_INIT;
static void sys_enter(void) { AcquireSRWLockExclusive(&sys_lock); }
static void sys_leave(void) { ReleaseSRWLockExclusive(&sys_lock); }
#else
static pthread_mutex_t sys_lock = PTHREAD_MUTEX_INITIALIZER;
static void sys_enter(void) { pthread_mutex_lock(&sys_lock); }
static void sys_leave(void) { pthread_mutex_unlock(&sys_lock); }
#endif

/* How many hold a descriptor, and how many are a reason to collect: twice those the last finalizer
   left, 64 at least */
static int64_t sys_open_count, sys_open_limit = 64;

static void sys_count_closed(void)   /* (under the lock) */
{
    sys_open_count--;
    sys_open_limit = sys_open_count > 32 ? 2 * sys_open_count : 64;
}

static int64_t file_crowded(void)
{
    int64_t crowded;
    sys_enter();
    crowded = sys_open_count >= sys_open_limit;
    if (crowded)
        sys_open_limit = 2 * sys_open_count;
    sys_leave();
    return crowded;
}

static int64_t file_pending(sys_file *f) { return f->used - f->from; }

/* The unwritten bytes to the system: 0, or an error, which leaves what is not written */
static int64_t file_flush(sys_file *f)
{
    while (f->from < f->used) {
        int64_t r = sys_write(f->fd, f->out + f->from, f->used - f->from);
        if (r < 0)
            return r;
        f->from += r;
    }
    f->from = f->used = 0;
    return 0;
}

/* The same where nobody is left to be told of an error */
static void file_flush_all(sys_file *f)
{
    if (f->fd >= 0)
        while (file_flush(f) == -EINTR) {}
}

static void sys_at_exit(void)
{
    sys_file *f;
    sys_enter();
    for (f = sys_files; f != NULL; f = f->next)
        file_flush_all(f);
    sys_leave();
}

static sys_file *file_new(int64_t fd, int64_t closefd)
{
    static int registered = 0;
    sys_file *f = (sys_file *)calloc(1, sizeof *f);
    if (f == NULL)
        return NULL;
    f->fd = fd;
    f->closefd = closefd != 0;
    sys_enter();
    if (!registered) {
        registered = 1;
        atexit(sys_at_exit);
    }
    f->next = sys_files;
    if (sys_files != NULL)
        sys_files->prev = f;
    sys_files = f;
    sys_open_count++;
    sys_leave();
    return f;
}

/* Its descriptor closed, if it is the file's to close; the unwritten bytes are the caller's to flush */
static int64_t file_close(sys_file *f)
{
    int64_t fd = f->fd;
    f->fd = -1;
    f->from = f->used = 0;
    if (fd >= 0) {
        sys_enter();
        sys_count_closed();
        sys_leave();
    }
    return fd >= 0 && f->closefd ? sys_close(fd) : 0;
}

/* The finalizer of a file the program let go of */
static void file_free(sys_file *f)
{
    sys_enter();
    if (f->prev != NULL)
        f->prev->next = f->next;
    else
        sys_files = f->next;
    if (f->next != NULL)
        f->next->prev = f->prev;
    sys_leave();
    file_flush_all(f);
    file_close(f);
    free(f->out);
    free(f);
}

static int64_t file_buffer(sys_file *f, int64_t size)
{
    char *p = (char *)malloc((size_t)size);
    if (p == NULL)
        return -ENOMEM;
    free(f->out);
    f->out = p;
    f->size = size;
    f->from = f->used = 0;
    return 0;
}

/* data[start .. start + n) to the system, past the buffer: how many bytes it took */
static int64_t file_write(sys_file *f, const char *data, int64_t start, int64_t n)
{
    return sys_write(f->fd, data + start, n);
}

/* data[start .. start + n) into the buffer: how many bytes it took, after a flush if it was full */
static int64_t file_put(sys_file *f, const char *data, int64_t start, int64_t n)
{
    if (n > f->size - f->used) {
        int64_t r = file_flush(f);
        if (r < 0)
            return r;
        if (n >= f->size)
            return sys_write(f->fd, data + start, n);
    }
    memcpy(f->out + f->used, data + start, (size_t)n);
    f->used += n;
    return n;
}
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
