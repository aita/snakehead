# SPDX-License-Identifier: MIT
"""snakehead_system: the C functions of the system that io and os call (docs/design/files.md), a cffi build
file that the compiler reads (docs/ffi.md, "snakehead.ffi").

The one layer of the standard library that calls the system. Every function is a few lines over the
C library or Win32, with what differs between systems inside it:

- a result below zero is an error: -errno, or -(65536 + GetLastError()) of a Win32 function. An error
  is given with the result, so that nothing between the two can change errno;
- a call that a signal interrupted gives -sys_code(EINTR): the caller passes a safe point, where a Ctrl+C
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
    typedef struct sys_map sys_map;
    typedef struct sys_export sys_export;

    const char *sys_data(void);
    int64_t sys_strerror(int64_t code);
    int64_t sys_is_windows(void);
    int64_t sys_no_children(void);
    int64_t sys_utf8_whole(const char *data, int64_t n);

    int64_t sys_open(const char *path, int64_t flags);
    int64_t sys_open_as(const char *path, int64_t flags, int64_t mode);
    int64_t sys_open_flag(int64_t which);
    int64_t sys_check(int64_t fd);
    int64_t sys_look(int64_t fd);
    int64_t sys_close(int64_t fd);
    int64_t sys_size_left(int64_t fd);
    int64_t sys_isatty(int64_t fd);
    int64_t sys_read(int64_t fd, int64_t n, int64_t waits);
    int64_t sys_read_on(int64_t fd, int64_t used, int64_t waits);
    int64_t sys_read_to(int64_t fd, const char *to, int64_t at, int64_t n);
    int64_t sys_seek(int64_t fd, int64_t offset, int64_t whence);
    int64_t sys_truncate(int64_t fd, int64_t size);

    int64_t sys_errno(int64_t which);
    int64_t sys_getcwd(void);
    int64_t sys_chdir(const char *path);
    int64_t sys_mkdir(const char *path, int64_t mode);
    int64_t sys_rmdir(const char *path);
    int64_t sys_unlink(const char *path);
    int64_t sys_rename(const char *from, const char *to, int64_t replace);
    int64_t sys_link(const char *from, const char *to);
    int64_t sys_symlink(const char *target, const char *path, int64_t is_directory);
    int64_t sys_readlink(const char *path);
    int64_t sys_chmod(const char *path, int64_t mode);
    int64_t sys_access(const char *path, int64_t mode);
    int64_t sys_utime(const char *path, int64_t atime_ns, int64_t mtime_ns, int64_t now);
    int64_t sys_stat(const char *path, int64_t follow);
    int64_t sys_fstat(int64_t fd);
    int64_t sys_stat_field(int64_t which);
    int64_t sys_listdir(const char *path);
    int64_t sys_write_fd(int64_t fd, const char *data, int64_t n);
    int64_t sys_pread(int64_t fd, int64_t n, int64_t offset);
    int64_t sys_pwrite(int64_t fd, const char *data, int64_t n, int64_t offset);
    int64_t sys_fsync(int64_t fd);
    int64_t sys_dup(int64_t fd);
    int64_t sys_pipe(void);
    int64_t sys_umask(int64_t mask);
    int64_t sys_pid(int64_t parent);
    int64_t sys_random(int64_t n);
    int64_t sys_environ(int64_t which);
    int64_t sys_setenv(const char *name, const char *value, int64_t unset);
    int64_t sys_cpus(void);
    int64_t sys_terminal(int64_t fd);
    int64_t sys_final_path(const char *path);
    int64_t sys_is_junction(const char *path);
    int64_t sys_copy(int64_t from, int64_t to);
    int64_t sys_rmtree(const char *path, int64_t all);
    int64_t sys_disk(const char *path, int64_t which);
    int64_t sys_exit_now(int64_t status);

    sys_file *file_new(int64_t fd, int64_t closefd, int64_t waits);
    void file_free(sys_file *f);
    int64_t file_crowded(void);
    int64_t file_buffer(sys_file *f, int64_t size);
    int64_t file_pending(sys_file *f);
    int64_t file_put(sys_file *f, const char *data, int64_t start, int64_t n);
    int64_t child_start(sys_file *f, const char *args, int64_t nargs, const char *programs, int64_t nprograms, const char *env, int64_t nenv, const char *cwd, int64_t in, int64_t out, int64_t err, const char *keep, int64_t nkeep, int64_t how, int64_t mask, int64_t group);
    int64_t child_step(void);
    int64_t child_poll(sys_file *f);
    int64_t child_sleep(sys_file *f, int64_t ms);
    int64_t child_signal(sys_file *f, int64_t number);
    int64_t child_ready(int64_t in, int64_t out, int64_t err, int64_t ms);
    int64_t sys_signal_name(int64_t number);
    int64_t file_put_now(sys_file *f, const char *data, int64_t n);
    int64_t random_buffer(sys_file *f, int64_t size);
    int64_t random_ahead(sys_file *f);
    int64_t random_line(sys_file *f);
    const char *random_take(sys_file *f, int64_t n);
    int64_t random_fill(sys_file *f);
    int64_t random_settle(sys_file *f, int64_t apart);
    int64_t random_near(sys_file *f, int64_t offset, int64_t whence);
    int64_t random_seek(sys_file *f, int64_t offset, int64_t whence);
    int64_t random_tell(sys_file *f);
    int64_t random_put_now(sys_file *f, const char *data, int64_t n);
    int64_t random_put(sys_file *f, const char *data, int64_t start, int64_t n);
    int64_t file_write(sys_file *f, const char *data, int64_t start, int64_t n);
    int64_t file_flush(sys_file *f);
    int64_t file_close(sys_file *f, int64_t drain);
    int64_t file_doom(sys_file *f, const char *path, int64_t kind);

    int64_t map_constant(int64_t which);
    sys_map *map_new(int64_t fd, int64_t length, int64_t shared, int64_t prot, int64_t offset);
    int64_t map_failed(sys_map *m);
    int64_t map_length(sys_map *m);
    int64_t map_address(sys_map *m, int64_t which);
    int64_t map_pin(sys_map *m);
    void map_unpin(sys_map *m);
    int64_t map_exports(sys_map *m);
    int64_t map_close(sys_map *m);
    void map_unmap(sys_map *m);
    void map_free(sys_map *m);
    int64_t map_find(sys_map *m, const char *part, int64_t n, int64_t start, int64_t stop, int64_t last);
    int64_t map_move(sys_map *m, int64_t to, int64_t from, int64_t n);
    int64_t map_flush(sys_map *m, int64_t start, int64_t n);
    int64_t map_advise(sys_map *m, int64_t advice, int64_t start, int64_t n);
    int64_t map_size(sys_map *m);
    sys_export *export_new(sys_map *m);
    void export_free(sys_export *e);
    int64_t export_count(sys_export *e, int64_t more);
""")
ffibuilder.set_source("snakehead_system", r"""
#define _CRT_RAND_S
#include <errno.h>
#include <signal.h>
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
#include <process.h>
#include <tlhelp32.h>
#include <wchar.h>
#define SYS_THREAD __declspec(thread)
#else
#include <dirent.h>
#include <poll.h>
#include <pthread.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/statvfs.h>
#if defined(__linux__)
#include <sys/syscall.h>
#elif defined(__APPLE__) || defined(__FreeBSD__)
#include <sys/event.h>
#endif
#if !defined(__EMSCRIPTEN__)
#include <sys/wait.h>
#endif
#include <time.h>
#include <unistd.h>
#if defined(__EMSCRIPTEN__)
#include <sys/random.h>
#endif
#define SYS_THREAD _Thread_local
#endif

enum { SYS_READ = 1, SYS_WRITE = 2, SYS_CREATE = 4, SYS_EXCL = 8, SYS_TRUNC = 16, SYS_APPEND = 32 };

/* -- the thread's buffer ------------------------------------------------------------- */

static SYS_THREAD char *sys_bytes;
static SYS_THREAD size_t sys_capacity;

#if defined(SNAKEHEAD_THREADS)
/* A thread's buffer goes with it */
#if defined(_WIN32)
static DWORD sys_ends;
static INIT_ONCE sys_ends_once = INIT_ONCE_STATIC_INIT;
static void WINAPI sys_thread_end(void *p)
{
    (void)p;
    free(sys_bytes);
    sys_bytes = NULL;
}
static BOOL CALLBACK sys_make_ends(PINIT_ONCE once, void *p, void **q)
{
    (void)once, (void)p, (void)q;
    sys_ends = FlsAlloc(sys_thread_end);
    return TRUE;
}
static void sys_until_end(void)
{
    InitOnceExecuteOnce(&sys_ends_once, sys_make_ends, NULL, NULL);
    FlsSetValue(sys_ends, &sys_ends);
}
#else
static pthread_key_t sys_ends;
static pthread_once_t sys_ends_once = PTHREAD_ONCE_INIT;
static void sys_thread_end(void *p)
{
    (void)p;
    free(sys_bytes);
    sys_bytes = NULL;
}
static void sys_make_ends(void) { pthread_key_create(&sys_ends, sys_thread_end); }
static void sys_until_end(void)
{
    pthread_once(&sys_ends_once, sys_make_ends);
    pthread_setspecific(sys_ends, &sys_ends);
}
#endif
#endif

/* Room for n bytes and a NUL; a large buffer is not kept for small calls */
static char *sys_room(size_t n)
{
    if (sys_bytes == NULL || sys_capacity < n + 1 || (sys_capacity > ((size_t)1 << 20) && n < sys_capacity / 4)) {
#if defined(SNAKEHEAD_THREADS)
        if (sys_bytes == NULL)
            sys_until_end();
#endif
        free(sys_bytes);
        sys_capacity = n + 1 < 4096 ? 4096 : n + 1;
        sys_bytes = (char *)malloc(sys_capacity);
        if (sys_bytes == NULL)
            sys_capacity = 0;
    }
    return sys_bytes;
}

static const char *sys_data(void) { return sys_bytes; }

/* The number of an error as Python sees it: the system's. On WebAssembly Linux's, not the C library's
   own, so that a program's 2 is ENOENT there too (runtime/src/errors.cpp) */
#if defined(__EMSCRIPTEN__)
static const short sys_numbers[][2] = {
    {EPERM, 1}, {ENOENT, 2}, {ESRCH, 3}, {EINTR, 4}, {EIO, 5}, {ENXIO, 6}, {E2BIG, 7}, {ENOEXEC, 8}, {EBADF,
    9}, {ECHILD, 10}, {EAGAIN, 11}, {ENOMEM, 12}, {EACCES, 13}, {EFAULT, 14}, {EBUSY, 16}, {EEXIST, 17},
    {EXDEV, 18}, {ENODEV, 19}, {ENOTDIR, 20}, {EISDIR, 21}, {EINVAL, 22}, {ENFILE, 23}, {EMFILE, 24},
    {ENOTTY, 25}, {EFBIG, 27}, {ENOSPC, 28}, {ESPIPE, 29}, {EROFS, 30}, {EMLINK, 31}, {EPIPE, 32}, {EDOM,
    33}, {ERANGE, 34}, {EDEADLK, 35}, {ENAMETOOLONG, 36}, {ENOLCK, 37}, {ENOSYS, 38}, {ENOTEMPTY, 39},
    {EILSEQ, 84}, {EINPROGRESS, 115}, {EALREADY, 114}, {ENOTSOCK, 88}, {EDESTADDRREQ, 89}, {EMSGSIZE, 90},
    {EPROTOTYPE, 91}, {ENOPROTOOPT, 92}, {EPROTONOSUPPORT, 93}, {EOPNOTSUPP, 95}, {EAFNOSUPPORT, 97},
    {EADDRINUSE, 98}, {EADDRNOTAVAIL, 99}, {ENETDOWN, 100}, {ENETUNREACH, 101}, {ENETRESET, 102},
    {ECONNABORTED, 103}, {ECONNRESET, 104}, {ENOBUFS, 105}, {EISCONN, 106}, {ENOTCONN, 107}, {ETIMEDOUT,
    110}, {ECONNREFUSED, 111}, {ELOOP, 40}, {EHOSTUNREACH, 113}, {ECANCELED, 125}, {EOVERFLOW, 75}, {EPROTO,
    71}, {EIDRM, 43}, {ENOMSG, 42}
};
static int64_t sys_code(int e)
{
    size_t i;
    for (i = 0; i < sizeof sys_numbers / sizeof sys_numbers[0]; i++)
        if (sys_numbers[i][0] == e)
            return sys_numbers[i][1];
    return e;
}
static int sys_native(int64_t code)
{
    size_t i;
    for (i = 0; i < sizeof sys_numbers / sizeof sys_numbers[0]; i++)
        if (sys_numbers[i][1] == code)
            return sys_numbers[i][0];
    return (int)code;
}
#else
static int64_t sys_code(int e) { return e; }
static int sys_native(int64_t code) { return (int)code; }
#endif

static int64_t sys_error(void) { return -sys_code(errno != 0 ? errno : EIO); }

/* The system that starts no child here yet: 1 Windows, 2 WebAssembly; 0 where one is started */
static int64_t sys_no_children(void)
{
#if defined(_WIN32)
    return 1;
#elif defined(__EMSCRIPTEN__)
    return 2;
#else
    return 0;
#endif
}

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
        return -sys_code(ENOMEM);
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
    text = strerror(sys_native(-code));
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

/* os.open(): the system's own flags and a mode */
static int64_t sys_open_as(const char *path, int64_t flags, int64_t mode)
{
#if defined(_WIN32)
    int fd;
    wchar_t *w = sys_wide(path);
    if (w == NULL)
        return sys_error();
    errno = 0;
    fd = _wopen(w, (int)flags | _O_NOINHERIT, (int)mode & (_S_IREAD | _S_IWRITE));
    free(w);
#else
    int fd = open(path, (int)flags | O_CLOEXEC, (mode_t)mode);
#endif
    return fd < 0 ? sys_error() : fd;
}

/* The os.O_* there are on every system, then those of POSIX and O_BINARY: 0 where there is none */
static int64_t sys_open_flag(int64_t which)
{
#if defined(_WIN32)
    static const int flags[] = { O_RDONLY, O_WRONLY, O_RDWR, O_APPEND, O_CREAT, O_EXCL, O_TRUNC, 0, 0, 0, 0, _O_BINARY };
#else
    static const int flags[] = { O_RDONLY, O_WRONLY, O_RDWR, O_APPEND, O_CREAT, O_EXCL, O_TRUNC, O_NONBLOCK, O_CLOEXEC,
                                 O_NOFOLLOW, O_DIRECTORY, 0 };
#endif
    return flags[which];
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
        return -sys_code(EISDIR);
    return !S_ISREG(st.st_mode);
#endif
}

/* The same with a file's size: 0 for one whose read may wait, 1 and the bytes of a file on a disk */
static int64_t sys_look(int64_t fd)
{
#if defined(_WIN32)
    struct _stat64 st;
    int r = 0;
    SYS_QUIET(r = _fstat64((int)fd, &st));
    if (r < 0)
        return sys_error();
    return (st.st_mode & _S_IFMT) != _S_IFREG ? 0 : 1 + (int64_t)st.st_size;
#else
    struct stat st;
    if (fstat((int)fd, &st) < 0)
        return sys_error();
    if (S_ISDIR(st.st_mode))
        return -sys_code(EISDIR);
    return !S_ISREG(st.st_mode) ? 0 : 1 + (int64_t)st.st_size;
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
static int64_t sys_read_at(int64_t fd, size_t at, int64_t n, int64_t waits)
{
    int64_t r = -1;
#if defined(_WIN32)
    SetLastError(0);
    SYS_QUIET(r = _read((int)fd, sys_bytes + at, (unsigned)n));
    if (waits && r <= 0 && GetLastError() == ERROR_OPERATION_ABORTED) {
        Sleep(50);   /* (the console's handler runs on a thread of its own) */
        return -sys_code(EINTR);
    }
#else
    if (waits) {
        struct pollfd p;
        p.fd = (int)fd;
        p.events = POLLIN;
        p.revents = 0;
        if (poll(&p, 1, -1) < 0 && errno == EINTR)
            return -sys_code(EINTR);
    }
    r = (int64_t)read((int)fd, sys_bytes + at, (size_t)n);
#endif
    return r < 0 ? sys_error() : r;
}

static int64_t sys_read(int64_t fd, int64_t n, int64_t waits)
{
    if (n < 0)
        return -sys_code(EINVAL);
    if (n > (waits ? 1 << 26 : INT_MAX))   /* (what a pipe or a terminal gives at once is less) */
        n = waits ? 1 << 26 : INT_MAX;
    if (sys_room((size_t)n) == NULL)
        return -sys_code(ENOMEM);
    return sys_read_at(fd, 0, n, waits);
}

/* More after the `used` bytes of the thread's buffer, which grows by half where it is full: how many; for all of a
   pipe, whose length nobody knows, without a piece of memory for each read */
static int64_t sys_read_on(int64_t fd, int64_t used, int64_t waits)
{
    if (used == 0 && sys_room(65536) == NULL)
        return -sys_code(ENOMEM);
    if (sys_capacity - (size_t)used < 65536) {
        size_t more = sys_capacity + sys_capacity / 2 + 65536;
        char *p = (char *)realloc(sys_bytes, more);
        if (p == NULL)
            return -sys_code(ENOMEM);
        sys_bytes = p;
        sys_capacity = more;
    }
    return sys_read_at(fd, (size_t)used, (int64_t)(sys_capacity - (size_t)used < INT_MAX ? sys_capacity - (size_t)used - 1 : INT_MAX - 1), waits);
}

/* The same of a file on a disk, into to[at .. at + n): a bytes io has just made and nothing else has
   seen, so that a large file is not copied once more */
static int64_t sys_read_to(int64_t fd, const char *to, int64_t at, int64_t n)
{
    int64_t r = -1;
    char *into = (char *)(uintptr_t)to + at;
    if (n > (1 << 30))
        n = 1 << 30;
#if defined(_WIN32)
    SYS_QUIET(r = _read((int)fd, into, (unsigned)n));
#else
    r = (int64_t)read((int)fd, into, (size_t)n);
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

/* The same of what is no file on a disk, whose reader may be slow: a Ctrl+C ends the wait. poll() promises
   room for PIPE_BUF bytes alone, so no more than that at a time; but all of them, as one write() of a
   descriptor that waits. An interrupt or an error after some of them: how many those were. */
static int64_t sys_write_waiting(int64_t fd, const char *p, int64_t n)
{
#if defined(_WIN32)
    return sys_write(fd, p, n);
#else
    int64_t done = 0;
    int flags = fcntl((int)fd, F_GETFL);
    if (flags < 0 || (flags & O_NONBLOCK) != 0)
        return sys_write(fd, p, n);
    do {
        struct pollfd w;
        int64_t r;
        w.fd = (int)fd;
        w.events = POLLOUT;
        w.revents = 0;
        if (poll(&w, 1, -1) < 0 && errno == EINTR)
            return done > 0 ? done : -sys_code(EINTR);
        r = sys_write(fd, p + done, n - done < PIPE_BUF ? n - done : PIPE_BUF);
        if (r < 0)
            return done > 0 ? done : r;
        done += r;
    } while (done < n);
    return done;
#endif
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

/* -- os ------------------------------------------------------------------------------- */

/* errno's constants, in the order of stdlib/errno.py */
/* (on Windows those of sockets are Winsock's, as CPython's are, and not the C library's of the same names) */
#if defined(_WIN32)
#define SYS_SOCKET(name) WSA##name
#else
#define SYS_SOCKET(name) name
#endif
static int64_t sys_errno(int64_t which)
{
    static const int numbers[] = {
        EPERM, ENOENT, ESRCH, EINTR, EIO, ENXIO, E2BIG, ENOEXEC, EBADF, ECHILD, EAGAIN, ENOMEM, EACCES,
        EFAULT, EBUSY, EEXIST, EXDEV, ENODEV, ENOTDIR, EISDIR, EINVAL, ENFILE, EMFILE, ENOTTY, EFBIG,
        ENOSPC, ESPIPE, EROFS, EMLINK, EPIPE, EDOM, ERANGE, EDEADLK, ENAMETOOLONG, ENOLCK, ENOSYS,
        ENOTEMPTY, EILSEQ,
        SYS_SOCKET(EWOULDBLOCK), SYS_SOCKET(EINPROGRESS), SYS_SOCKET(EALREADY), SYS_SOCKET(ENOTSOCK),
        SYS_SOCKET(EDESTADDRREQ), SYS_SOCKET(EMSGSIZE), SYS_SOCKET(EPROTOTYPE), SYS_SOCKET(ENOPROTOOPT),
        SYS_SOCKET(EPROTONOSUPPORT), SYS_SOCKET(EOPNOTSUPP), SYS_SOCKET(EAFNOSUPPORT), SYS_SOCKET(EADDRINUSE),
        SYS_SOCKET(EADDRNOTAVAIL), SYS_SOCKET(ENETDOWN), SYS_SOCKET(ENETUNREACH), SYS_SOCKET(ENETRESET),
        SYS_SOCKET(ECONNABORTED), SYS_SOCKET(ECONNRESET), SYS_SOCKET(ENOBUFS), SYS_SOCKET(EISCONN),
        SYS_SOCKET(ENOTCONN), SYS_SOCKET(ETIMEDOUT), SYS_SOCKET(ECONNREFUSED), SYS_SOCKET(ELOOP),
        SYS_SOCKET(EHOSTUNREACH),
        ECANCELED, EOVERFLOW, ENOTSUP, EPROTO, EIDRM, ENOMSG
    };
    return which >= 0 && which < (int64_t)(sizeof numbers / sizeof numbers[0]) ? sys_code(numbers[which]) : -1;
}

/* The thread's buffer given n bytes of text */
static int64_t sys_give(const char *text, size_t n)
{
    if (sys_room(n) == NULL)
        return -sys_code(ENOMEM);
    memcpy(sys_bytes, text, n);
    return (int64_t)n;
}

/* A directory's names to the thread's buffer: from a letter, the name and a NUL for each to all the
   letters, then a NUL and the name for each, which Python splits once */
static int64_t sys_give_names(const char *all, size_t used)
{
    size_t i, k = 0;
    if (used == 0)
        return 0;
    if (sys_room(used) == NULL)
        return -sys_code(ENOMEM);
    for (i = 0; i < used; i += strlen(all + i) + 1)
        sys_bytes[k++] = all[i];
    for (i = 0; i < used;) {
        size_t n = strlen(all + i + 1);
        sys_bytes[k++] = 0;
        memcpy(sys_bytes + k, all + i + 1, n);
        k += n;
        i += n + 2;
    }
    return (int64_t)k;
}

static SYS_THREAD int64_t sys_stats[16];
static int64_t sys_stat_field(int64_t which) { return which >= 0 && which < 16 ? sys_stats[which] : 0; }

#if defined(_WIN32)

static int64_t sys_win_error(void)
{
    DWORD e = GetLastError();
    return -(int64_t)(e != 0 ? e : ERROR_INVALID_FUNCTION) - 65536;
}

/* A call of a wide function on one path, or two: BOOL, FALSE an error */
#define SYS_ON_PATH(path, w, call) do { \
        BOOL ok; int64_t failed = 0; \
        wchar_t *w = sys_wide(path); \
        if (w == NULL) return -sys_code(ENOMEM); \
        ok = (call); \
        if (!ok) failed = sys_win_error(); \
        free(w); \
        return failed; \
    } while (0)

static int64_t sys_getcwd(void)
{
    wchar_t w[32768];
    DWORD n = GetCurrentDirectoryW(32768, w);
    return n == 0 ? sys_win_error() : sys_narrow(w, n);
}
static int64_t sys_chdir(const char *path) { SYS_ON_PATH(path, w, SetCurrentDirectoryW(w)); }
static int64_t sys_mkdir(const char *path, int64_t mode) { (void)mode; SYS_ON_PATH(path, w, CreateDirectoryW(w, NULL)); }
static int64_t sys_rmdir(const char *path) { SYS_ON_PATH(path, w, RemoveDirectoryW(w)); }

/* (a link to a directory is removed as a directory is, as CPython removes it) */
static BOOL sys_delete(const wchar_t *w)
{
    WIN32_FILE_ATTRIBUTE_DATA d;
    if (GetFileAttributesExW(w, GetFileExInfoStandard, &d) && (d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
        && (d.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT))
        return RemoveDirectoryW(w);
    return DeleteFileW(w);
}
static int64_t sys_unlink(const char *path) { SYS_ON_PATH(path, w, sys_delete(w)); }

static int64_t sys_two(const char *a, const char *b, int what, DWORD flags)
{
    int64_t failed = 0;
    BOOL ok = FALSE;
    wchar_t *x = sys_wide(a), *y = sys_wide(b);
    if (x == NULL || y == NULL)
        failed = -sys_code(ENOMEM);
    else {
        ok = what == 0 ? MoveFileExW(x, y, flags) : what == 1 ? CreateHardLinkW(y, x, NULL)
           : (BOOL)CreateSymbolicLinkW(y, x, flags);
        if (!ok)
            failed = sys_win_error();
    }
    free(x);
    free(y);
    return failed;
}
static int64_t sys_rename(const char *from, const char *to, int64_t replace)
{
    return sys_two(from, to, 0, replace ? MOVEFILE_REPLACE_EXISTING : 0);
}
static int64_t sys_link(const char *from, const char *to) { return sys_two(from, to, 1, 0); }
static int64_t sys_symlink(const char *target, const char *path, int64_t is_directory)
{
    /* (2: without the privilege, in developer mode) */
    return sys_two(target, path, 2, (is_directory ? SYMBOLIC_LINK_FLAG_DIRECTORY : 0) | 2);
}

static HANDLE sys_look_at(const wchar_t *w, int follow)
{
    return CreateFileW(w, FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING,
                       FILE_FLAG_BACKUP_SEMANTICS | (follow ? 0 : FILE_FLAG_OPEN_REPARSE_POINT), NULL);
}

/* The path a handle has, without its \\?\ (os.path.realpath) */
static int64_t sys_is_junction(const char *path)
{
    WIN32_FIND_DATAW found;
    HANDLE h;
    wchar_t *w = sys_wide(path);
    DWORD a;
    if (w == NULL)
        return -sys_code(ENOMEM);
    a = GetFileAttributesW(w);
    h = a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_REPARSE_POINT) ? FindFirstFileW(w, &found) : INVALID_HANDLE_VALUE;
    free(w);
    if (h == INVALID_HANDLE_VALUE)
        return 0;
    FindClose(h);
    return found.dwReserved0 == 0xA0000003;   /* IO_REPARSE_TAG_MOUNT_POINT */
}
static int64_t sys_final_path(const char *path)
{
    wchar_t out[32768], *w = sys_wide(path), *p = out;
    int64_t r;
    DWORD n = 0;
    HANDLE h;
    if (w == NULL)
        return -sys_code(ENOMEM);
    h = sys_look_at(w, 1);
    r = h == INVALID_HANDLE_VALUE ? sys_win_error() : 0;
    if (r == 0) {
        n = GetFinalPathNameByHandleW(h, out, 32768, 0);
        r = n == 0 || n >= 32768 ? sys_win_error() : 0;
        CloseHandle(h);
    }
    free(w);
    if (r < 0)
        return r;
    if (n > 8 && wcsncmp(p, L"\\\\?\\UNC\\", 8) == 0) { p += 6; n -= 6; p[0] = L'\\'; }
    else if (n > 4 && wcsncmp(p, L"\\\\?\\", 4) == 0) { p += 4; n -= 4; }
    return sys_narrow(p, n);
}

/* What a symbolic link or a junction points to (REPARSE_DATA_BUFFER, which the SDK keeps for drivers) */
static int64_t sys_readlink(const char *path)
{
    static SYS_THREAD union { unsigned char bytes[16384]; uint32_t align; } b;
    wchar_t *w = sys_wide(path);
    int64_t r;
    DWORD n = 0, tag, at;
    USHORT offset, length;
    HANDLE h;
    BOOL ok;
    if (w == NULL)
        return -sys_code(ENOMEM);
    h = sys_look_at(w, 0);
    free(w);
    if (h == INVALID_HANDLE_VALUE)
        return sys_win_error();
    ok = DeviceIoControl(h, 0x900A8 /* FSCTL_GET_REPARSE_POINT */, NULL, 0, b.bytes, sizeof b.bytes, &n, NULL);
    r = ok ? 0 : sys_win_error();
    CloseHandle(h);
    if (r < 0)
        return r;
    memcpy(&tag, b.bytes, 4);
    memcpy(&offset, b.bytes + 8, 2);
    memcpy(&length, b.bytes + 10, 2);
    at = tag == IO_REPARSE_TAG_SYMLINK ? 20 : 16;
    if (tag != IO_REPARSE_TAG_SYMLINK && tag != IO_REPARSE_TAG_MOUNT_POINT)
        return -sys_code(EINVAL);
    {
        wchar_t *name = (wchar_t *)(b.bytes + at + offset);
        size_t k = length / sizeof(wchar_t);
        if (k > 4 && wcsncmp(name, L"\\??\\", 4) == 0)
            name[1] = L'\\';   /* (the kernel's \??\ is \\?\ to a program) */
        return sys_narrow(name, k);
    }
}

static int64_t sys_chmod(const char *path, int64_t mode)
{
    int64_t failed = 0;
    wchar_t *w = sys_wide(path);
    DWORD a;
    if (w == NULL)
        return -sys_code(ENOMEM);
    a = GetFileAttributesW(w);
    if (a == INVALID_FILE_ATTRIBUTES
        || !SetFileAttributesW(w, mode & _S_IWRITE ? a & ~(DWORD)FILE_ATTRIBUTE_READONLY : a | FILE_ATTRIBUTE_READONLY))
        failed = sys_win_error();
    free(w);
    return failed;
}

static int64_t sys_access(const char *path, int64_t mode)
{
    wchar_t *w = sys_wide(path);
    DWORD a;
    if (w == NULL)
        return 0;
    a = GetFileAttributesW(w);
    free(w);
    return a != INVALID_FILE_ATTRIBUTES && (!(mode & 2) || !(a & FILE_ATTRIBUTE_READONLY) || (a & FILE_ATTRIBUTE_DIRECTORY));
}

#define SYS_EPOCH 116444736000000000LL   /* 1970 in 100 ns since 1601 */
static FILETIME sys_filetime(int64_t ns)
{
    FILETIME t;
    uint64_t v = (uint64_t)(ns / 100 + SYS_EPOCH);
    t.dwLowDateTime = (DWORD)v;
    t.dwHighDateTime = (DWORD)(v >> 32);
    return t;
}
static int64_t sys_ns(FILETIME t)
{
    return ((int64_t)(((uint64_t)t.dwHighDateTime << 32) | t.dwLowDateTime) - SYS_EPOCH) * 100;
}

static int64_t sys_utime(const char *path, int64_t atime_ns, int64_t mtime_ns, int64_t now)
{
    int64_t failed = 0;
    wchar_t *w = sys_wide(path);
    FILETIME a, m;
    HANDLE h;
    if (w == NULL)
        return -sys_code(ENOMEM);
    h = CreateFileW(w, FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
    free(w);
    if (h == INVALID_HANDLE_VALUE)
        return sys_win_error();
    if (now) {
        GetSystemTimeAsFileTime(&a);
        m = a;
    }
    else {
        a = sys_filetime(atime_ns);
        m = sys_filetime(mtime_ns);
    }
    if (!SetFileTime(h, NULL, &a, &m))
        failed = sys_win_error();
    CloseHandle(h);
    return failed;
}

/* sys_stats from a handle, as CPython's _Py_attribute_data_to_stat */
static int64_t sys_stat_handle(HANDLE h, const wchar_t *name)
{
    BY_HANDLE_FILE_INFORMATION i;
    int64_t mode;
    if (!GetFileInformationByHandle(h, &i))
        return sys_win_error();
    mode = i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? _S_IFDIR | 0111 : _S_IFREG;
    mode |= i.dwFileAttributes & FILE_ATTRIBUTE_READONLY ? 0444 : 0666;
    if (i.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
        FILE_ATTRIBUTE_TAG_INFO tag;
        if (GetFileInformationByHandleEx(h, FileAttributeTagInfo, &tag, sizeof tag) && tag.ReparseTag == IO_REPARSE_TAG_SYMLINK)
            mode = (mode & ~(int64_t)_S_IFMT) | 0120000;
    }
    if (name != NULL && !(i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        const wchar_t *dot = wcsrchr(name, L'.');
        if (dot != NULL && (_wcsicmp(dot, L".exe") == 0 || _wcsicmp(dot, L".bat") == 0 || _wcsicmp(dot, L".cmd") == 0 || _wcsicmp(dot, L".com") == 0))
            mode |= 0111;
    }
    sys_stats[0] = mode;
    sys_stats[1] = (int64_t)(((uint64_t)i.nFileIndexHigh << 32) | i.nFileIndexLow);
    sys_stats[2] = i.dwVolumeSerialNumber;
    sys_stats[3] = i.nNumberOfLinks;
    sys_stats[4] = sys_stats[5] = 0;
    sys_stats[6] = (int64_t)(((uint64_t)i.nFileSizeHigh << 32) | i.nFileSizeLow);
    sys_stats[7] = sys_ns(i.ftLastAccessTime);
    sys_stats[8] = sys_ns(i.ftLastWriteTime);
    sys_stats[9] = sys_ns(i.ftCreationTime);
    sys_stats[10] = sys_stats[11] = 0;
    return 0;
}

static int64_t sys_stat(const char *path, int64_t follow)
{
    wchar_t *w = sys_wide(path);
    HANDLE h;
    int64_t r;
    if (w == NULL)
        return -sys_code(ENOMEM);
    h = sys_look_at(w, follow != 0);
    r = h == INVALID_HANDLE_VALUE ? sys_win_error() : sys_stat_handle(h, w);
    if (h != INVALID_HANDLE_VALUE)
        CloseHandle(h);
    free(w);
    return r;
}

static int64_t sys_fstat(int64_t fd)
{
    intptr_t h = -1;
    SYS_QUIET(h = _get_osfhandle((int)fd));
    if (h == -1)
        return -sys_code(EBADF);
    if (GetFileType((HANDLE)h) != FILE_TYPE_DISK) {
        memset(sys_stats, 0, sizeof sys_stats);
        sys_stats[0] = GetFileType((HANDLE)h) == FILE_TYPE_CHAR ? _S_IFCHR : 0010000;
        return 0;
    }
    return sys_stat_handle((HANDLE)h, NULL);
}

/* The names in a directory: for each a letter (d a directory, f a file, l a link), the name, a NUL */
static int64_t sys_list_raw(const char *path)
{
    WIN32_FIND_DATAW d;
    HANDLE h;
    char *all = NULL;
    size_t used = 0, room = 0, n = strlen(path);
    int64_t r = 0;
    wchar_t *w;
    char *pattern = (char *)malloc(n + 5);
    if (pattern == NULL)
        return -sys_code(ENOMEM);
    memcpy(pattern, path, n);
    if (n > 0 && path[n - 1] != '/' && path[n - 1] != '\\' && path[n - 1] != ':')
        pattern[n++] = '\\';
    memcpy(pattern + n, "*.*", 4);
    w = sys_wide(pattern);
    free(pattern);
    if (w == NULL)
        return -sys_code(ENOMEM);
    h = FindFirstFileW(w, &d);
    free(w);
    if (h == INVALID_HANDLE_VALUE)
        return GetLastError() == ERROR_FILE_NOT_FOUND ? 0 : sys_win_error();
    do {
        if (wcscmp(d.cFileName, L".") == 0 || wcscmp(d.cFileName, L"..") == 0)
            continue;
        r = sys_narrow(d.cFileName, wcslen(d.cFileName));
        if (r < 0)
            break;
        if (used + (size_t)r + 2 > room) {
            char *more = (char *)realloc(all, room = 2 * room + (size_t)r + 256);
            if (more == NULL) {
                r = -sys_code(ENOMEM);
                break;
            }
            all = more;
        }
        all[used++] = (d.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) && d.dwReserved0 == IO_REPARSE_TAG_SYMLINK ? 'l'
                      : d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? 'd' : 'f';
        memcpy(all + used, sys_bytes, (size_t)r);
        used += (size_t)r;
        all[used++] = 0;
        r = 0;
    } while (FindNextFileW(h, &d));
    if (r == 0 && GetLastError() != ERROR_NO_MORE_FILES)
        r = sys_win_error();
    FindClose(h);
    if (r == 0)
        r = used > 0 ? sys_give(all, used) : 0;
    free(all);
    return r;
}

static int64_t sys_listdir(const char *path)
{
    char *all;
    int64_t r = sys_list_raw(path);
    if (r <= 0)
        return r;
    all = (char *)malloc((size_t)r);
    if (all == NULL)
        return -sys_code(ENOMEM);
    memcpy(all, sys_bytes, (size_t)r);
    r = sys_give_names(all, (size_t)r);
    free(all);
    return r;
}

static int64_t sys_fsync(int64_t fd)
{
    int r = 0;
    SYS_QUIET(r = _commit((int)fd));
    return r < 0 ? sys_error() : 0;
}
static int64_t sys_dup(int64_t fd)
{
    int r = 0;
    SYS_QUIET(r = _dup((int)fd));
    return r < 0 ? sys_error() : r;
}
static int64_t sys_pipe(void)
{
    int f[2];
    if (_pipe(f, 65536, _O_BINARY | _O_NOINHERIT) < 0)
        return sys_error();
    return ((int64_t)f[0] << 32) | (int64_t)f[1];
}
static int64_t sys_umask(int64_t mask) { int before = 0; (void)_umask_s((int)mask, &before); return before; }

static int64_t sys_pid(int64_t parent)
{
    if (!parent)
        return (int64_t)GetCurrentProcessId();
    {
        PROCESSENTRY32W p;
        DWORD me = GetCurrentProcessId(), found = 0;
        HANDLE h = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (h == INVALID_HANDLE_VALUE)
            return sys_win_error();
        p.dwSize = sizeof p;
        if (Process32FirstW(h, &p))
            do {
                if (p.th32ProcessID == me)
                    found = p.th32ParentProcessID;
            } while (found == 0 && Process32NextW(h, &p));
        CloseHandle(h);
        return (int64_t)found;
    }
}

static int64_t sys_random(int64_t n)
{
    int64_t i;
    if (sys_room((size_t)n) == NULL)
        return -sys_code(ENOMEM);
    for (i = 0; i < n; i += 4) {   /* (rand_s: the system's generator, without another library) */
        unsigned v = 0;
        if (rand_s(&v) != 0)
            return -sys_code(EIO);
        memcpy(sys_bytes + i, &v, (size_t)(n - i < 4 ? n - i : 4));
    }
    return n;
}

static int64_t sys_environ(int64_t which)
{
    if (_wenviron == NULL)
        (void)_wgetenv(L"");   /* (makes the wide environment of a program with a narrow main) */
    if (_wenviron == NULL || _wenviron[which] == NULL)
        return -1;
    return sys_narrow(_wenviron[which], wcslen(_wenviron[which]));
}
static int64_t sys_setenv(const char *name, const char *value, int64_t unset)
{
    wchar_t *n = sys_wide(name), *v = sys_wide(unset ? "" : value);
    int r = n == NULL || v == NULL ? ENOMEM : (int)_wputenv_s(n, v);
    free(n);
    free(v);
    return -(int64_t)r;
}

static int64_t sys_cpus(void) { SYSTEM_INFO i; GetSystemInfo(&i); return (int64_t)i.dwNumberOfProcessors; }

static int64_t sys_terminal(int64_t fd)
{
    CONSOLE_SCREEN_BUFFER_INFO i;
    HANDLE h = GetStdHandle(fd == 0 ? STD_INPUT_HANDLE : fd == 1 ? STD_OUTPUT_HANDLE : STD_ERROR_HANDLE);
    if (!GetConsoleScreenBufferInfo(h, &i))
        return sys_win_error();
    return ((int64_t)(i.srWindow.Right - i.srWindow.Left + 1) << 32) | (int64_t)(i.srWindow.Bottom - i.srWindow.Top + 1);
}

#else  /* POSIX */

static int64_t sys_getcwd(void)
{
    size_t n = 1024;
    for (;; n *= 2) {
        if (sys_room(n) == NULL)
            return -sys_code(ENOMEM);
        if (getcwd(sys_bytes, n) != NULL)
            return (int64_t)strlen(sys_bytes);
        if (errno != ERANGE)
            return sys_error();
    }
}
static int64_t sys_chdir(const char *path) { return chdir(path) < 0 ? sys_error() : 0; }
static int64_t sys_mkdir(const char *path, int64_t mode) { return mkdir(path, (mode_t)mode) < 0 ? sys_error() : 0; }
static int64_t sys_rmdir(const char *path) { return rmdir(path) < 0 ? sys_error() : 0; }
static int64_t sys_unlink(const char *path) { return unlink(path) < 0 ? sys_error() : 0; }
static int64_t sys_rename(const char *from, const char *to, int64_t replace)
{
    (void)replace;
    return rename(from, to) < 0 ? sys_error() : 0;
}
static int64_t sys_link(const char *from, const char *to) { return link(from, to) < 0 ? sys_error() : 0; }
static int64_t sys_symlink(const char *target, const char *path, int64_t is_directory)
{
    (void)is_directory;
    return symlink(target, path) < 0 ? sys_error() : 0;
}
static int64_t sys_readlink(const char *path)
{
    size_t n = 256;
    for (;; n *= 2) {
        ssize_t r;
        if (sys_room(n) == NULL)
            return -sys_code(ENOMEM);
        r = readlink(path, sys_bytes, n);
        if (r < 0)
            return sys_error();
        if ((size_t)r < n)
            return (int64_t)r;
    }
}
static int64_t sys_final_path(const char *path) { (void)path; return -sys_code(ENOSYS); }
static int64_t sys_is_junction(const char *path) { (void)path; return 0; }
static int64_t sys_chmod(const char *path, int64_t mode) { return chmod(path, (mode_t)mode) < 0 ? sys_error() : 0; }
static int64_t sys_access(const char *path, int64_t mode) { return access(path, (int)mode) == 0; }
static int64_t sys_utime(const char *path, int64_t atime_ns, int64_t mtime_ns, int64_t now)
{
    struct timespec t[2];
    int64_t ns[2], i;
    ns[0] = atime_ns;
    ns[1] = mtime_ns;
    for (i = 0; i < 2; i++) {
        int64_t rest = ns[i] % 1000000000;
        t[i].tv_sec = (time_t)(ns[i] / 1000000000 - (rest < 0));
        t[i].tv_nsec = (long)(rest < 0 ? rest + 1000000000 : rest);
    }
    return utimensat(AT_FDCWD, path, now ? NULL : t, 0) < 0 ? sys_error() : 0;
}

#if defined(__APPLE__)
#define SYS_NS(st, which) ((int64_t)(st).st_##which##timespec.tv_sec * 1000000000 + (st).st_##which##timespec.tv_nsec)
#else
#define SYS_NS(st, which) ((int64_t)(st).st_##which##tim.tv_sec * 1000000000 + (st).st_##which##tim.tv_nsec)
#endif
static int64_t sys_keep_stat(int r, const struct stat *st)
{
    if (r < 0)
        return sys_error();
    sys_stats[0] = (int64_t)st->st_mode;
    sys_stats[1] = (int64_t)st->st_ino;
    sys_stats[2] = (int64_t)st->st_dev;
    sys_stats[3] = (int64_t)st->st_nlink;
    sys_stats[4] = (int64_t)st->st_uid;
    sys_stats[5] = (int64_t)st->st_gid;
    sys_stats[6] = (int64_t)st->st_size;
    sys_stats[7] = SYS_NS(*st, a);
    sys_stats[8] = SYS_NS(*st, m);
    sys_stats[9] = SYS_NS(*st, c);
    sys_stats[10] = (int64_t)st->st_blksize;
    sys_stats[11] = (int64_t)st->st_blocks;
    return 0;
}
static int64_t sys_stat(const char *path, int64_t follow)
{
    struct stat st;
    return sys_keep_stat(follow ? stat(path, &st) : lstat(path, &st), &st);
}
static int64_t sys_fstat(int64_t fd)
{
    struct stat st;
    return sys_keep_stat(fstat((int)fd, &st), &st);
}

/* The names in a directory: for each a letter (d a directory, f a file, l a link, o another kind,
   u not known), the name, a NUL */
#if defined(__EMSCRIPTEN__)
#define SYS_KIND(e) DT_UNKNOWN   /* (node's file system gives a link the kind of what it points to) */
#else
#define SYS_KIND(e) (e)->d_type
#endif
static int64_t sys_names(DIR *d, char **names, size_t *n_names)
{
    char *all = NULL;
    size_t used = 0, room = 0;
    int64_t r = 0;
    struct dirent *e;
    for (;;) {
        size_t n;
        errno = 0;
        e = readdir(d);
        if (e == NULL) {
            if (errno != 0)
                r = sys_error();
            break;
        }
        if (strcmp(e->d_name, ".") == 0 || strcmp(e->d_name, "..") == 0)
            continue;
        n = strlen(e->d_name);
        if (used + n + 2 > room) {
            char *more = (char *)realloc(all, room = 2 * room + n + 256);
            if (more == NULL) {
                r = -sys_code(ENOMEM);
                break;
            }
            all = more;
        }
        all[used++] = SYS_KIND(e) == DT_DIR ? 'd' : SYS_KIND(e) == DT_REG ? 'f' : SYS_KIND(e) == DT_LNK ? 'l' : SYS_KIND(e) == DT_UNKNOWN ? 'u' : 'o';
        memcpy(all + used, e->d_name, n + 1);
        used += n + 1;
    }
    if (r < 0) {
        free(all);
        all = NULL;
        used = 0;
    }
    *names = all;
    *n_names = used;
    return r;
}
static DIR *sys_opendir(const char *path)
{
#if defined(__EMSCRIPTEN__)
    /* (its opendir does not follow a link to a directory unless the path ends in a slash) */
    size_t n = strlen(path);
    if (n > 0 && path[n - 1] != '/') {
        DIR *d;
        char *slashed = (char *)malloc(n + 2);
        if (slashed == NULL) {
            errno = ENOMEM;
            return NULL;
        }
        memcpy(slashed, path, n);
        memcpy(slashed + n, "/", 2);
        d = opendir(slashed);
        free(slashed);
        return d;
    }
#endif
    return opendir(path);
}
static int64_t sys_listdir(const char *path)
{
    char *all;
    size_t used;
    int64_t r;
    DIR *d = sys_opendir(path);
    if (d == NULL)
        return sys_error();
    r = sys_names(d, &all, &used);
    closedir(d);
    if (r == 0)
        r = sys_give_names(all, used);
    free(all);
    return r;
}

static int64_t sys_fsync(int64_t fd) { return fsync((int)fd) < 0 ? sys_error() : 0; }
static int64_t sys_dup(int64_t fd) { int r = fcntl((int)fd, F_DUPFD_CLOEXEC, 0); return r < 0 ? sys_error() : r; }
static int sys_pipe_of(int f[2])
{
#if defined(__linux__)
    return pipe2(f, O_CLOEXEC);   /* (so that no other thread's child has it) */
#else
    if (pipe(f) < 0)
        return -1;
    (void)fcntl(f[0], F_SETFD, FD_CLOEXEC);
    (void)fcntl(f[1], F_SETFD, FD_CLOEXEC);
    return 0;
#endif
}
static int64_t sys_pipe(void)
{
    int f[2];
    if (sys_pipe_of(f) < 0)
        return sys_error();
    return ((int64_t)f[0] << 32) | (int64_t)f[1];
}
static int64_t sys_umask(int64_t mask) { return (int64_t)umask((mode_t)mask); }
static int64_t sys_pid(int64_t parent) { return (int64_t)(parent ? getppid() : getpid()); }

static int64_t sys_random(int64_t n)
{
    int64_t at = 0;
    if (sys_room((size_t)n) == NULL)
        return -sys_code(ENOMEM);
#if defined(__APPLE__)   /* (iOS has no getentropy()) */
    arc4random_buf(sys_bytes, (size_t)n);
    at = n;
#else
    while (at < n) {   /* (getentropy gives 256 bytes at most) */
        int64_t k = n - at < 256 ? n - at : 256;
        if (getentropy(sys_bytes + at, (size_t)k) < 0)
            return sys_error();
        at += k;
    }
#endif
    return at;
}

extern char **environ;
static int64_t sys_environ(int64_t which)
{
    if (environ == NULL || environ[which] == NULL)
        return -1;
    return sys_give(environ[which], strlen(environ[which]));
}
static int64_t sys_setenv(const char *name, const char *value, int64_t unset)
{
    return (unset ? unsetenv(name) : setenv(name, value, 1)) < 0 ? sys_error() : 0;
}

static int64_t sys_cpus(void) { return (int64_t)sysconf(_SC_NPROCESSORS_ONLN); }

static int64_t sys_terminal(int64_t fd)
{
    struct winsize w;
    if (ioctl((int)fd, TIOCGWINSZ, &w) < 0)
        return sys_error();
    return ((int64_t)w.ws_col << 32) | (int64_t)w.ws_row;
}
#endif

/* n bytes of data to a descriptor, past any file: how many it took */
static int64_t sys_write_fd(int64_t fd, const char *data, int64_t n)
{
    return sys_check(fd) > 0 ? sys_write_waiting(fd, data, n) : sys_write(fd, data, n);
}

/* Up to n bytes from offset on into the thread's buffer, and n bytes of data written there: how many. The
   descriptor's own position stays. (Windows has neither: os does not call them there) */
static int64_t sys_pread(int64_t fd, int64_t n, int64_t offset)
{
#if defined(_WIN32)
    (void)fd; (void)n; (void)offset;
    return -sys_code(EINVAL);
#else
    int64_t r;
    if (n > INT_MAX)
        n = INT_MAX;
    if (n < 0 || offset < 0)   /* (WebAssembly's reads at 0) */
        return -sys_code(EINVAL);
    if (sys_room((size_t)n) == NULL)
        return -sys_code(ENOMEM);
    r = (int64_t)pread((int)fd, sys_bytes, (size_t)n, (off_t)offset);
    return r < 0 ? sys_error() : r;
#endif
}

static int64_t sys_pwrite(int64_t fd, const char *data, int64_t n, int64_t offset)
{
#if defined(_WIN32)
    (void)fd; (void)data; (void)n; (void)offset;
    return -sys_code(EINVAL);
#else
    int64_t r;
    if (offset < 0)
        return -sys_code(EINVAL);
    r = (int64_t)pwrite((int)fd, data, (size_t)(n > INT_MAX ? INT_MAX : n), (off_t)offset);
    return r < 0 ? sys_error() : r;
#endif
}

/* Some bytes of one descriptor to another, a megabyte or by the system all at once: how many, 0 at
   the end */
static int64_t sys_copy(int64_t from, int64_t to)
{
    int64_t n, at = 0;
#if defined(__linux__) && (!defined(__ANDROID__) || __ANDROID_API__ >= 34)
    /* (refused between some file systems, and 0 for a file whose size is not known, as of /proc) */
    ssize_t k = copy_file_range((int)from, NULL, (int)to, NULL, (size_t)1 << 30, 0);
    if (k > 0)
        return (int64_t)k;
#endif
    n = sys_read(from, 1 << 20, 0);
    if (n <= 0)
        return n;
    while (at < n) {
        int64_t r = sys_write(to, sys_bytes + at, n - at);
        if (r == -sys_code(EINTR))
            continue;
        if (r < 0)
            return r;
        at += r;
    }
    return n;
}

/* os._exit(): nothing of the program's runs */
static int64_t sys_exit_now(int64_t status) { _exit((int)status); return 0; }

/* -- a tree removed --------------------------------------------------------------------- */

/* path[0 .. n) is what is being removed; what fails is noted and the rest goes on */
typedef struct {
    char *path;
    size_t path_room;
    char *notes;
    size_t used, room;
    int all;             /* go on after a failure */
    int no_memory;       /* or stopped by one: nothing more is removed */
    int stopped;
} sys_removal;

/* A failure: a letter for what failed (l lstat, i a link, o open, s scandir, u unlink, r rmdir), the
   negative result, a space, the path, a NUL */
static void sys_note(sys_removal *m, char what, int64_t code)
{
    size_t n = strlen(m->path);
    m->stopped = !m->all;
    if (m->used + n + 32 > m->room) {
        size_t room = 2 * m->room + n + 256;
        char *more = (char *)realloc(m->notes, room);
        if (more == NULL) {
            m->no_memory = 1;
            return;
        }
        m->notes = more;
        m->room = room;
    }
    m->used += (size_t)sprintf(m->notes + m->used, "%c%lld ", what, (long long)code);
    memcpy(m->notes + m->used, m->path, n + 1);
    m->used += n + 1;
}

/* name put after the first n characters of the path: its new length, 0 if there is no memory */
static size_t sys_below(sys_removal *m, size_t n, const char *name)
{
    size_t k = strlen(name);
    if (n + k + 2 > m->path_room) {
        size_t room = 2 * (n + k + 2);
        char *more = (char *)realloc(m->path, room);
        if (more == NULL) {
            m->no_memory = 1;
            return 0;
        }
        m->path = more;
        m->path_room = room;
    }
#if defined(_WIN32)
    if (n > 0 && m->path[n - 1] != '/' && m->path[n - 1] != '\\' && m->path[n - 1] != ':')
        m->path[n++] = '\\';
#else
    if (n > 0 && m->path[n - 1] != '/')
        m->path[n++] = '/';
#endif
    memcpy(m->path + n, name, k + 1);
    return n + k;
}

#if defined(_WIN32)
/* Whether the path is a directory's own, not a link's or a junction's to one */
static int sys_own_directory(const char *path)
{
    DWORD a;
    wchar_t *w = sys_wide(path);
    if (w == NULL)
        return 0;
    a = GetFileAttributesW(w);
    free(w);
    return a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY) && !(a & FILE_ATTRIBUTE_REPARSE_POINT);
}

static int64_t sys_clear(sys_removal *m, size_t n)
{
    char *names;
    size_t used, i;
    int64_t r = sys_list_raw(m->path);
    if (r < 0) {
        sys_note(m, 's', r);
        return 0;
    }
    used = (size_t)r;
    names = (char *)malloc(used + 1);
    if (names == NULL) {
        m->no_memory = 1;
        return 0;
    }
    memcpy(names, sys_bytes, used);
    for (i = 0; i < used && !m->no_memory && !m->stopped; i += strlen(names + i) + 1) {
        size_t k = sys_below(m, n, names + i + 1);
        if (k == 0)
            break;
        if (names[i] == 'd' && sys_own_directory(m->path)) {
            sys_clear(m, k);
            r = m->stopped ? 0 : sys_rmdir(m->path);
            if (r < 0 && r != -65536 - ERROR_FILE_NOT_FOUND && r != -65536 - ERROR_PATH_NOT_FOUND)
                sys_note(m, 'r', r);
        }
        else {
            r = sys_unlink(m->path);
            if (r < 0 && r != -65536 - ERROR_FILE_NOT_FOUND && r != -65536 - ERROR_PATH_NOT_FOUND)
                sys_note(m, 'u', r);
        }
    }
    m->path[n] = 0;
    free(names);
    return 0;
}

static void sys_remove_tree(sys_removal *m, size_t n)
{
    int64_t r = sys_stat(m->path, 0);
    if (r < 0) {
        sys_note(m, 'l', r);
        return;
    }
    if (!sys_own_directory(m->path) && ((int)sys_stats[0] & _S_IFMT) != _S_IFREG) {
        sys_note(m, 'i', 0);
        return;
    }
    sys_clear(m, n);
    r = m->stopped ? 0 : sys_rmdir(m->path);
    if (r < 0)
        sys_note(m, 'r', r);
}
#else
/* What is in the open directory fd, whose path is n long; fd is closed. By descriptors, so that a
   directory another program replaces by a link is not followed (as shutil.rmtree does) */
static void sys_clear(sys_removal *m, int fd, size_t n)
{
    char *names = NULL;
    size_t used = 0, i, count = 0, *directories = NULL;
    int64_t r;
    DIR *d = fdopendir(fd);
    if (d == NULL) {
        sys_note(m, 's', sys_error());
        close(fd);
        return;
    }
    r = sys_names(d, &names, &used);
    if (r < 0)
        sys_note(m, 's', r);
    /* (in CPython's order, which a failure leaves the rest by: the files, then the directories from the
       last) */
    directories = (size_t *)malloc((used / 3 + 1) * sizeof(size_t));
    if (directories == NULL)
        m->no_memory = 1;
    for (i = 0; i < used && !m->no_memory && !m->stopped; i += strlen(names + i) + 1) {
        const char *name = names + i + 1;
        struct stat st;
        if (sys_below(m, n, name) == 0)
            break;
        if (names[i] == 'd' || (names[i] == 'u' && fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISDIR(st.st_mode))) {
            directories[count++] = i;
            continue;
        }
        if (unlinkat(fd, name, 0) < 0 && errno != ENOENT)
            sys_note(m, 'u', sys_error());
    }
    while (count > 0 && !m->no_memory && !m->stopped) {
        const char *name = names + directories[--count] + 1;
        struct stat before, after;
        int below;
        size_t k = sys_below(m, n, name);
        if (k == 0)
            break;
        if (fstatat(fd, name, &before, AT_SYMLINK_NOFOLLOW) < 0) {
            if (errno != ENOENT)
                sys_note(m, 'l', sys_error());
            continue;
        }
        below = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
        if (below < 0) {
            if (errno != ENOENT)
                sys_note(m, 'o', sys_error());
            continue;
        }
        if (fstat(below, &after) < 0 || before.st_dev != after.st_dev || before.st_ino != after.st_ino) {
            close(below);
            sys_note(m, 'i', 0);
            continue;
        }
        sys_clear(m, below, k);
        if (!m->stopped && unlinkat(fd, name, AT_REMOVEDIR) < 0 && errno != ENOENT)
            sys_note(m, 'r', sys_error());
    }
    m->path[n] = 0;
    free(directories);
    free(names);
    closedir(d);
}

static void sys_remove_tree(sys_removal *m, size_t n)
{
    struct stat before, after;
    int fd;
    if (lstat(m->path, &before) < 0) {
        sys_note(m, 'l', sys_error());
        return;
    }
    fd = open(m->path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        sys_note(m, 'o', sys_error());
        return;
    }
    if (fstat(fd, &after) < 0 || before.st_dev != after.st_dev || before.st_ino != after.st_ino) {
        close(fd);
        sys_note(m, 'i', 0);
        return;
    }
    sys_clear(m, fd, n);
    if (!m->stopped && rmdir(m->path) < 0)
        sys_note(m, 'r', sys_error());
}
#endif

/* The tree at path removed: how many bytes of notes on what failed are in the thread's buffer. It stops
   at the first failure unless [all] */
static int64_t sys_rmtree(const char *path, int64_t all)
{
    sys_removal m;
    int64_t r;
    size_t n = strlen(path);
    memset(&m, 0, sizeof m);
    m.path = (char *)malloc(n + 256);
    if (m.path == NULL)
        return -sys_code(ENOMEM);
    m.path_room = n + 256;
    m.all = all != 0;
    memcpy(m.path, path, n + 1);
    sys_remove_tree(&m, n);
    r = m.no_memory ? -sys_code(ENOMEM) : m.used > 0 ? sys_give(m.notes, m.used) : 0;
    free(m.path);
    free(m.notes);
    return r;
}

/* The space of the disk that holds path: all of it (0), used (1), free (2) */
static int64_t sys_disk(const char *path, int64_t which)
{
#if defined(_WIN32)
    ULARGE_INTEGER here, all, left;
    BOOL ok;
    wchar_t *w = sys_wide(path);
    if (w == NULL)
        return -sys_code(ENOMEM);
    ok = GetDiskFreeSpaceExW(w, &here, &all, &left);
    free(w);
    if (!ok)
        return sys_win_error();
    return (int64_t)(which == 0 ? all.QuadPart : which == 1 ? all.QuadPart - left.QuadPart : left.QuadPart);
#else
    struct statvfs v;
    if (statvfs(path, &v) < 0)
        return sys_error();
    return (int64_t)v.f_frsize * (int64_t)(which == 0 ? v.f_blocks : which == 1 ? v.f_blocks - v.f_bfree : v.f_bavail);
#endif
}

/* -- open files ----------------------------------------------------------------------- */

typedef struct sys_file sys_file;
struct sys_file {
    int64_t fd;          /* -1 once closed */
    int closefd, waits;  /* (waits: sys_check's) */
    char *out;           /* the bytes not written yet: out[from .. used) */
    int64_t from, used, size;
    /* a BufferedRandom's, whose buffer is for both (random_buffer): out[0 .. have) is the file's bytes, those of
       out[from .. used) not written yet, where it wrote; pos, where the program is; raw, where the system's position is;
       at, that position in the file, -1 where it is not known. Nothing there: pos, raw and have are 0. */
    int random, wrote;
    int64_t pos, raw, have, at;
    int64_t child, code; /* a child process's number and status (child_start) */
    int running;
    char *doomed;        /* a path to remove when the record is freed or the program ends */
    int tree;            /* it is a directory's, with all that is in it */
#if !defined(SNAKEHEAD_THREADS)
#elif defined(_WIN32)
    SRWLOCK lock;
#else
    pthread_mutex_t lock;
#endif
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

/* One file's lock: what each operation of its buffer holds in a program with threads, so that two of
   them that write to one file lose no bytes (each write() whole, as under CPython's lock) */
#if !defined(SNAKEHEAD_THREADS)
static void file_enter(sys_file *f) { (void)f; }
static int file_enter_now(sys_file *f) { (void)f; return 1; }
static void file_leave(sys_file *f) { (void)f; }
#elif defined(_WIN32)
static void file_enter(sys_file *f) { AcquireSRWLockExclusive(&f->lock); }
static int file_enter_now(sys_file *f) { return TryAcquireSRWLockExclusive(&f->lock); }
static void file_leave(sys_file *f) { ReleaseSRWLockExclusive(&f->lock); }
#else
static void file_enter(sys_file *f) { pthread_mutex_lock(&f->lock); }
static int file_enter_now(sys_file *f) { return pthread_mutex_trylock(&f->lock) == 0; }
static void file_leave(sys_file *f) { pthread_mutex_unlock(&f->lock); }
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

static int64_t file_pending(sys_file *f)
{
    int64_t n;
    file_enter(f);
    n = f->used - f->from;
    file_leave(f);
    return n;
}

static int64_t file_write_some(sys_file *f, const char *p, int64_t n)
{
    return f->waits ? sys_write_waiting(f->fd, p, n) : sys_write(f->fd, p, n);
}

/* The system's position moved, for a BufferedRandom: where it is then, or an error */
static int64_t random_move(sys_file *f, int64_t offset, int64_t whence)
{
    int64_t r = sys_seek(f->fd, offset, whence);
    if (r >= 0)
        f->at = r;
    return r;
}

/* The unwritten bytes to the system: 0, or an error, which leaves what is not written (under the file's lock) */
static int64_t file_drain(sys_file *f)
{
    if (f->random && f->from < f->used && f->raw != f->from) {
        int64_t r = random_move(f, f->from - f->raw, 1);
        if (r < 0)
            return r;
        f->raw = f->from;
    }
    while (f->from < f->used) {
        int64_t r = file_write_some(f, f->out + f->from, f->used - f->from);
        if (r < 0)
            return r;
        f->from += r;
        f->raw = f->from;
        if (f->at >= 0)
            f->at += r;
        if (f->waits && f->from < f->used)   /* interrupted after some of them: the program is asked first */
            return -sys_code(EINTR);
    }
    f->from = f->used = 0;
    f->wrote = 0;
    return 0;
}
static int64_t file_flush(sys_file *f)
{
    int64_t r;
    file_enter(f);
    r = file_drain(f);
    file_leave(f);
    return r;
}

/* The same where nobody is left to be told of an error */
static void file_flush_all(sys_file *f)
{
    if (f->fd >= 0)
        while (file_flush(f) == -sys_code(EINTR)) {}
}

/* The temporary file or directory whose record this is removed: 1 if that failed */
static int file_remove(sys_file *f)
{
    int left;
    char *bytes = sys_bytes;   /* a finalizer's own buffer: the thread's may hold an answer not read yet */
    size_t capacity = sys_capacity;
    if (f->doomed == NULL)
        return 0;
    sys_bytes = NULL;
    sys_capacity = 0;
    left = f->tree ? sys_rmtree(f->doomed, 1) != 0 : sys_unlink(f->doomed) != 0;
    free(sys_bytes);
    sys_bytes = bytes;
    sys_capacity = capacity;
    if (left)
        return 1;
    free(f->doomed);
    f->doomed = NULL;
    return 0;
}

/* What to remove with the record: a file (kind 1), a tree (2), nothing any more (0) */
static int64_t file_doom(sys_file *f, const char *path, int64_t kind)
{
    char *p = NULL;
    if (kind != 0) {
        size_t n = strlen(path) + 1;
        p = (char *)malloc(n);
        if (p == NULL)
            return -sys_code(ENOMEM);
        memcpy(p, path, n);
    }
    sys_enter();
    free(f->doomed);
    f->doomed = p;
    f->tree = kind == 2;
    sys_leave();
    return 0;
}

static void sys_at_exit(void)
{
    sys_file *f;
    int doomed = 0;
    sys_enter();
    for (f = sys_files; f != NULL; f = f->next)
        file_flush_all(f);
    for (f = sys_files; f != NULL; f = f->next)
        doomed |= f->doomed != NULL;
    if (doomed) {
        for (f = sys_files; f != NULL; f = f->next)
            if (f->fd > 2 && f->closefd) {   /* (Windows removes no open file) */
                sys_close(f->fd);
                f->fd = -1;
            }
        for (f = sys_files; f != NULL; f = f->next)
            (void)file_remove(f);
    }
    sys_leave();
}

#if defined(SNAKEHEAD_THREADS)
/* The same under threads that run yet: a file that one of them is writing to is left to it */
static void sys_cut_short(void)
{
    sys_file *f;
    sys_enter();
    for (f = sys_files; f != NULL; f = f->next)
        if (file_enter_now(f)) {
            if (f->fd >= 0)
                while (file_drain(f) == -sys_code(EINTR)) {}
            file_leave(f);
        }
    for (f = sys_files; f != NULL; f = f->next)
        (void)file_remove(f);
    sys_leave();
}
#endif

static void file_link(sys_file *f)   /* (under the lock) */
{
    f->prev = NULL;
    f->next = sys_files;
    if (sys_files != NULL)
        sys_files->prev = f;
    sys_files = f;
}

#if defined(SNAKEHEAD_THREADS)
/* The runtime's (threads.cpp): what runs where a Ctrl+C cuts the wait for the other threads at the
   program's end short, and exit() with its atexit functions cannot be called under them */
extern void snakehead_when_cut_short(void (*run)(void));
#endif

static sys_file *file_new(int64_t fd, int64_t closefd, int64_t waits)
{
    static int registered = 0;
    sys_file *f = (sys_file *)calloc(1, sizeof *f);
    if (f == NULL)
        return NULL;
    f->fd = fd;
    f->closefd = closefd != 0;
    f->waits = waits != 0;
#if !defined(SNAKEHEAD_THREADS)
#elif defined(_WIN32)
    InitializeSRWLock(&f->lock);
#else
    pthread_mutex_init(&f->lock, NULL);
#endif
    sys_enter();
    if (!registered) {
        registered = 1;
        atexit(sys_at_exit);
#if defined(SNAKEHEAD_THREADS)
        snakehead_when_cut_short(sys_cut_short);
#endif
    }
    file_link(f);
    if (fd >= 0)   /* (a temporary directory's has none) */
        sys_open_count++;
    sys_leave();
    return f;
}

/* Its descriptor closed, if it is the file's to close. [drain]: the unwritten bytes written first, those of
   another thread's last write too, under one lock with the close; interrupted there (EINTR), it is
   open still. Without it they are lost: an error of theirs was told already. */
static int64_t file_close(sys_file *f, int64_t drain)
{
    int64_t fd, r = 0;
    file_enter(f);
    if (drain && f->fd >= 0) {
        r = file_drain(f);
        if (r == -sys_code(EINTR)) {
            file_leave(f);
            return r;
        }
    }
    fd = f->fd;
    f->fd = -1;
    f->from = f->used = f->pos = f->raw = f->have = 0;
    f->wrote = 0;
    file_leave(f);
    if (fd >= 0) {
        sys_enter();
        sys_count_closed();
        sys_leave();
    }
    if (fd >= 0 && f->closefd) {
        int64_t closed = sys_close(fd);
        if (r == 0)
            r = closed;
    }
    return r;
}

/* -- child processes (stdlib/subprocess.py; docs/design/subprocess.md) -----------------------

   A child has a record of the files' kind, so that its finalizer is file_free: running is 1 until its
   status is taken, under the record's lock, by whichever thread asks first; code is Python's returncode. */

enum { CHILD_RUNS = -1000000 };
enum { CHILD_CLOSE = 1, CHILD_SIGNALS = 2, CHILD_SESSION = 4, CHILD_CWD = 8, CHILD_ENV = 16 };

/* The step of a start that failed: 1 cwd, 2 the program, 0 before the child's own */
static SYS_THREAD int64_t sys_child_step;
static int64_t child_step(void) { return sys_child_step; }

/* The name of a signal, for CalledProcessError's text: how many bytes */
static int64_t sys_signal_name(int64_t number)
{
    static const struct { int number; const char *name; } names[] = {
        {SIGINT, "SIGINT"}, {SIGILL, "SIGILL"}, {SIGABRT, "SIGABRT"}, {SIGFPE, "SIGFPE"}, {SIGSEGV, "SIGSEGV"}, {SIGTERM, "SIGTERM"},
#if !defined(_WIN32)
        {SIGHUP, "SIGHUP"}, {SIGQUIT, "SIGQUIT"}, {SIGTRAP, "SIGTRAP"}, {SIGBUS, "SIGBUS"}, {SIGKILL, "SIGKILL"}, {SIGUSR1, "SIGUSR1"},
        {SIGUSR2, "SIGUSR2"}, {SIGPIPE, "SIGPIPE"}, {SIGALRM, "SIGALRM"}, {SIGCHLD, "SIGCHLD"}, {SIGCONT, "SIGCONT"}, {SIGSTOP, "SIGSTOP"},
        {SIGTSTP, "SIGTSTP"}, {SIGTTIN, "SIGTTIN"}, {SIGTTOU, "SIGTTOU"}, {SIGURG, "SIGURG"}, {SIGXCPU, "SIGXCPU"}, {SIGXFSZ, "SIGXFSZ"},
        {SIGVTALRM, "SIGVTALRM"}, {SIGPROF, "SIGPROF"}, {SIGWINCH, "SIGWINCH"}, {SIGIO, "SIGIO"}, {SIGSYS, "SIGSYS"},
#if defined(SIGSTKFLT)
        {SIGSTKFLT, "SIGSTKFLT"},
#endif
#if defined(SIGPWR)
        {SIGPWR, "SIGPWR"},
#endif
#endif
    };
    size_t i;
    for (i = 0; i < sizeof names / sizeof names[0]; ++i)
        if (names[i].number == number)
            return sys_give(names[i].name, strlen(names[i].name));
    return 0;
}

#if defined(_WIN32) || defined(__EMSCRIPTEN__)

static int64_t child_start(sys_file *f, const char *args, int64_t nargs, const char *programs, int64_t nprograms, const char *env, int64_t nenv,
                           const char *cwd, int64_t in, int64_t out, int64_t err, const char *keep, int64_t nkeep, int64_t how, int64_t mask, int64_t group)
{
    (void)f, (void)args, (void)nargs, (void)programs, (void)nprograms, (void)env, (void)nenv, (void)cwd, (void)in, (void)out, (void)err;
    (void)keep, (void)nkeep, (void)how, (void)mask, (void)group;
    sys_child_step = 0;
    return -sys_code(ENOTSUP);
}
static int64_t child_poll(sys_file *f) { return f->code; }
static int64_t child_sleep(sys_file *f, int64_t ms) { (void)f, (void)ms; return 0; }
static int64_t child_signal(sys_file *f, int64_t number) { (void)f, (void)number; return 0; }
static int64_t child_ready(int64_t in, int64_t out, int64_t err, int64_t ms) { (void)in, (void)out, (void)err, (void)ms; return -sys_code(ENOTSUP); }
static void child_free(sys_file *f) { (void)f; }

#else

#if defined(__SANITIZE_THREAD__) || defined(__SANITIZE_ADDRESS__)
#define CHILD_FORK 1
#elif defined(__has_feature)
#if __has_feature(thread_sanitizer) || __has_feature(address_sanitizer)
#define CHILD_FORK 1
#endif
#endif
#if !defined(__linux__) && !defined(CHILD_FORK)
#define CHILD_FORK 1
#endif

/* Children that nobody waits for any more: reaped where the next one starts (CPython's _active) */
typedef struct sys_orphan sys_orphan;
struct sys_orphan { pid_t pid; sys_orphan *next; };
static sys_orphan *sys_orphans;

static void child_reap_orphans(void)
{
    sys_orphan **at;
    sys_enter();
    for (at = &sys_orphans; *at != NULL;) {
        sys_orphan *o = *at;
        if (waitpid(o->pid, NULL, WNOHANG) == 0) {
            at = &o->next;
        } else {
            *at = o->next;
            free(o);
        }
    }
    sys_leave();
}

/* What the child is given, all of it made before the fork */
typedef struct {
    char **args, **programs, **env;
    const char *cwd;
    int in, out, err, tell;
    const int *keep;
    int nkeep, how, mask, group, most;
    const sigset_t *signals;   /* the parent's mask */
} child_plan;

static int child_kept(const child_plan *p, int fd)
{
    int i;
    if (fd == p->tell)
        return 1;
    for (i = 0; i < p->nkeep; ++i)
        if (p->keep[i] == fd)
            return 1;
    return 0;
}

static int child_inherit(int fd)
{
    int flags = fcntl(fd, F_GETFD);
    return flags < 0 ? -1 : fcntl(fd, F_SETFD, flags & ~FD_CLOEXEC);
}

/* fd as the child's descriptor `as` */
static int child_place(int fd, int as)
{
    if (fd < 0)
        return 0;
    return fd == as ? child_inherit(fd) : dup2(fd, as) < 0 ? -1 : 0;
}

/* The descriptors from 3 on closed, but those to keep, by calls that allocate nothing */
static void child_close(const child_plan *p)
{
    int fd;
#if defined(__linux__) && defined(SYS_close_range)
    /* the gaps between the kept ones (keep is in order; tell among them) */
    int from = 3, i = 0, told = p->tell < 3, whole = 1;
    while (whole && (i < p->nkeep || !told)) {
        int next = told || (i < p->nkeep && p->keep[i] < p->tell) ? p->keep[i++] : (told = 1, p->tell);
        if (next > from)
            whole = syscall(SYS_close_range, (unsigned)from, (unsigned)(next - 1), 0) == 0;
        if (next >= from)
            from = next + 1;
    }
    if (whole && syscall(SYS_close_range, (unsigned)from, ~0u, 0) == 0)
        return;
#endif
    for (fd = 3; fd < p->most; ++fd)
        if (!child_kept(p, fd))
            close(fd);
}

/* In the child, which may share the parent's memory (vfork): system calls and locals alone. Never returns. */
static void child_run(const child_plan *p)
{
    int told[2] = { 0, 0 };   /* the step, the error */
    int in = p->in, out = p->out, err = p->err, i, saved = 0;
    ssize_t sent;

    /* every handler of the parent's to its default before a signal can come: it would run on shared memory */
    for (i = 1; i < NSIG; ++i) {
        struct sigaction now;
        if (i == SIGKILL || i == SIGSTOP || sigaction(i, NULL, &now) < 0 || now.sa_handler == SIG_DFL || now.sa_handler == SIG_IGN)
            continue;
        memset(&now, 0, sizeof now);
        now.sa_handler = SIG_DFL;
        sigemptyset(&now.sa_mask);
        (void)sigaction(i, &now, NULL);
    }
    (void)pthread_sigmask(SIG_SETMASK, p->signals, NULL);

    for (i = 0; i < p->nkeep; ++i)
        if (child_inherit(p->keep[i]) < 0)
            goto failed;
    /* (one that is 0, 1 or 2 itself is moved out of the way before that number is given away) */
    if (out == 0 && (out = dup(out)) < 0)
        goto failed;
    while (err == 0 || err == 1)
        if ((err = dup(err)) < 0)
            goto failed;
    if (child_place(in, 0) < 0 || child_place(out, 1) < 0 || child_place(err, 2) < 0)
        goto failed;
    if ((p->how & CHILD_CWD) != 0 && chdir(p->cwd) < 0) {
        told[0] = 1;
        goto failed;
    }
    if (p->mask >= 0)
        umask((mode_t)p->mask);
    if ((p->how & CHILD_SIGNALS) != 0) {
        signal(SIGPIPE, SIG_DFL);
        signal(SIGXFSZ, SIG_DFL);
    }
    if ((p->how & CHILD_SESSION) != 0)
        (void)setsid();
    if (p->group >= 0 && setpgid(0, p->group) < 0)
        goto failed;
    if ((p->how & CHILD_CLOSE) != 0)
        child_close(p);
    told[0] = 2;
    for (i = 0; p->programs[i] != NULL; ++i) {
        if ((p->how & CHILD_ENV) != 0)
            execve(p->programs[i], p->args, p->env);
        else
            execv(p->programs[i], p->args);
        if (errno != ENOENT && errno != ENOTDIR && saved == 0)
            saved = errno;
    }
    if (saved != 0)
        errno = saved;
failed:
    told[1] = errno;
    do
        sent = write(p->tell, told, sizeof told);
    while (sent < 0 && errno == EINTR);
    _exit(255);
}

/* The fork in a function of its own: what the child of a vfork writes on the stack is below the parent's */
static __attribute__((noinline)) pid_t child_fork(const child_plan *p)
{
    pid_t pid;
#if !defined(CHILD_FORK)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
    pid = vfork();
#pragma GCC diagnostic pop
    if (pid < 0)   /* (refused, as by a sandbox) */
        pid = fork();
#else
    pid = fork();
#endif
    if (pid == 0)
        child_run(p);
    return pid;
}

/* n texts, one after another with a NUL after each, as an array with NULL at its end */
static char **child_texts(const char *texts, int64_t n)
{
    char **out = (char **)malloc(((size_t)n + 1) * sizeof *out);
    int64_t i;
    if (out == NULL)
        return NULL;
    for (i = 0; i < n; ++i) {
        out[i] = (char *)(uintptr_t)texts;
        texts += strlen(texts) + 1;
    }
    out[n] = NULL;
    return out;
}

static int64_t child_start(sys_file *f, const char *args, int64_t nargs, const char *programs, int64_t nprograms, const char *env, int64_t nenv,
                           const char *cwd, int64_t in, int64_t out, int64_t err, const char *keep, int64_t nkeep, int64_t how, int64_t mask, int64_t group)
{
    child_plan p;
    sigset_t all, before;
    int tell[2] = { -1, -1 }, told[2] = { 0, 0 }, fault = 0;
    int *kept = NULL;
    pid_t pid = -1;
    int64_t i;
    long most = sysconf(_SC_OPEN_MAX);
    ssize_t got;

    sys_child_step = 0;
    child_reap_orphans();
    memset(&p, 0, sizeof p);
    p.args = child_texts(args, nargs);
    p.programs = child_texts(programs, nprograms);
    p.env = child_texts(env, nenv);
    kept = (int *)malloc(((size_t)nkeep + 1) * sizeof *kept);
    if (p.args == NULL || p.programs == NULL || p.env == NULL || kept == NULL) {
        fault = ENOMEM;
        goto done;
    }
    for (i = 0; i < nkeep; ++i)
        kept[i] = (int)strtol(keep, (char **)(uintptr_t)&keep, 10);
    if (sys_pipe_of(tell) < 0) {
        fault = errno;
        goto done;
    }
    /* (not a number the child gives to one of its three) */
    for (i = 0; i < 2; ++i)
        if (tell[i] < 3) {
            int high = fcntl(tell[i], F_DUPFD_CLOEXEC, 3);
            if (high < 0) {
                fault = errno;
                goto done;
            }
            close(tell[i]);
            tell[i] = high;
        }
    p.cwd = cwd;
    p.in = (int)in;
    p.out = (int)out;
    p.err = (int)err;
    p.tell = tell[1];
    p.keep = kept;
    p.nkeep = (int)nkeep;
    p.how = (int)how;
    p.mask = (int)mask;
    p.group = (int)group;
    p.most = most < 0 || most > INT_MAX ? 65536 : (int)most;
    p.signals = &before;
    sigfillset(&all);
    pthread_sigmask(SIG_SETMASK, &all, &before);
    pid = child_fork(&p);
    if (pid < 0)
        fault = errno;
    pthread_sigmask(SIG_SETMASK, &before, NULL);
    close(tell[1]);
    tell[1] = -1;
    if (pid > 0) {
        do
            got = read(tell[0], told, sizeof told);
        while (got < 0 && errno == EINTR);
        if (got == (ssize_t)sizeof told) {   /* it is no program: gone, with the reason */
            while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
            sys_child_step = told[0];
            fault = told[1];
        } else {
            file_enter(f);
            f->child = pid;
            f->running = 1;
            f->code = CHILD_RUNS;
            file_leave(f);
        }
    }
done:
    if (tell[0] >= 0)
        close(tell[0]);
    if (tell[1] >= 0)
        close(tell[1]);
    free(p.args);
    free(p.programs);
    free(p.env);
    free(kept);
    return fault != 0 ? -sys_code(fault) : (int64_t)pid;
}

/* Its status taken if it has one (the lock held): one that something else has reaped counts as 0, as CPython's */
static void child_ask(sys_file *f)
{
    int status = 0;
    pid_t r;
    if (!f->running)
        return;
    do
        r = waitpid((pid_t)f->child, &status, WNOHANG);
    while (r < 0 && errno == EINTR);
    if (r == 0)
        return;
    f->running = 0;
    f->code = r < 0 ? 0 : WIFSIGNALED(status) ? -(int64_t)WTERMSIG(status) : (int64_t)WEXITSTATUS(status);
}

/* Python's returncode, or CHILD_RUNS */
static int64_t child_poll(sys_file *f)
{
    int64_t code;
    file_enter(f);
    child_ask(f);
    code = f->code;
    file_leave(f);
    return code;
}

/* Waits until the child may have ended, or ms have passed (less than 0: no limit), or a signal came (EINTR) */
static int64_t child_sleep(sys_file *f, int64_t ms)
{
    struct timespec t;
#if defined(__linux__) && defined(SYS_pidfd_open)
    int fd = -1, over;
    file_enter(f);   /* (its number is its own while the status is not taken) */
    child_ask(f);
    over = !f->running;
    if (!over)
        fd = (int)syscall(SYS_pidfd_open, (pid_t)f->child, 0);
    file_leave(f);
    if (over)
        return 0;
    if (fd >= 0) {
        struct pollfd p;
        int r, fault;
        p.fd = fd;
        p.events = POLLIN;
        p.revents = 0;
        r = poll(&p, 1, ms < 0 ? -1 : ms > INT_MAX ? INT_MAX : (int)ms);
        fault = errno;
        close(fd);
        return r < 0 && fault == EINTR ? -sys_code(EINTR) : 0;
    }
#elif defined(__APPLE__) || defined(__FreeBSD__)
    int queue = kqueue();
    if (queue >= 0) {
        struct kevent ask, answer;
        int r, fault;
        EV_SET(&ask, (uintptr_t)f->child, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
        t.tv_sec = (time_t)(ms / 1000);
        t.tv_nsec = (long)(ms % 1000) * 1000000;
        r = kevent(queue, &ask, 1, &answer, 1, ms < 0 ? NULL : &t);
        fault = errno;
        close(queue);
        return r < 0 && fault == EINTR ? -sys_code(EINTR) : 0;   /* (gone already: ESRCH) */
    }
#endif
    /* a moment: the caller asks again */
    if (ms < 0 || ms > 20)
        ms = 20;
    t.tv_sec = 0;
    t.tv_nsec = (long)ms * 1000000;
    return nanosleep(&t, NULL) < 0 && errno == EINTR ? -sys_code(EINTR) : 0;
}

/* A signal to a child that runs yet; none to a process that has got its number since */
static int64_t child_signal(sys_file *f, int64_t number)
{
    int64_t r = 0;
    file_enter(f);
    child_ask(f);
    if (f->running && kill((pid_t)f->child, (int)number) < 0 && errno != ESRCH)
        r = sys_error();
    file_leave(f);
    return r;
}

/* The record goes: a child that runs yet is left for the next start to reap */
static void child_free(sys_file *f)
{
    sys_orphan *o;
    if (!f->running)
        return;
    child_ask(f);
    if (f->running && (o = (sys_orphan *)malloc(sizeof *o)) != NULL) {
        o->pid = (pid_t)f->child;
        sys_enter();
        o->next = sys_orphans;
        sys_orphans = o;
        sys_leave();
    }
}

/* Which of a child's pipes can go on, of those that are not -1: 1 to write into, 2 and 4 to read from; 0 once ms
   have passed */
static int64_t child_ready(int64_t in, int64_t out, int64_t err, int64_t ms)
{
    struct pollfd p[3];
    int64_t which = 0;
    int i, r;
    p[0].fd = (int)in;
    p[1].fd = (int)out;
    p[2].fd = (int)err;
    for (i = 0; i < 3; ++i) {
        p[i].events = i == 0 ? POLLOUT : POLLIN;
        p[i].revents = 0;
    }
    r = poll(p, 3, ms < 0 ? -1 : ms > INT_MAX ? INT_MAX : (int)ms);
    if (r < 0)
        return sys_error();
    for (i = 0; i < 3; ++i)
        if (p[i].revents != 0)
            which |= 1 << i;
    return which;
}

#endif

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
    file_close(f, 0);
    child_free(f);
    free(f->out);
    f->out = NULL;
    if (file_remove(f)) {
        /* a file whose own record was not freed yet, which Windows does not remove: at the end */
        sys_enter();
        file_link(f);
        sys_leave();
        return;
    }
    free(f);
}

static int64_t file_buffer(sys_file *f, int64_t size)
{
    char *p = (uint64_t)size > SIZE_MAX / 2 ? NULL : (char *)malloc((size_t)size);
    if (p == NULL)
        return -sys_code(ENOMEM);
    file_enter(f);
    free(f->out);
    f->out = p;
    f->size = size;
    f->from = f->used = 0;
    file_leave(f);
    return 0;
}

/* data[start .. start + n) to the system, past the buffer: how many bytes it took */
static int64_t file_write(sys_file *f, const char *data, int64_t start, int64_t n)
{
    int64_t r;
    file_enter(f);
    r = file_write_some(f, data + start, n);
    file_leave(f);
    return r;
}

/* All of data into the buffer where that waits for nothing: 1, or 0 where it was not done */
static int64_t file_put_now(sys_file *f, const char *data, int64_t n)
{
    int64_t done;
    if (!file_enter_now(f))
        return 0;
    done = f->fd >= 0 && n <= f->size - f->used && n < f->size;
    if (done) {
        memcpy(f->out + f->used, data, (size_t)n);
        f->used += n;
    }
    file_leave(f);
    return done;
}

/* data[start .. start + n) into the buffer: how many bytes it took, after a flush if it was full */
static int64_t file_put(sys_file *f, const char *data, int64_t start, int64_t n)
{
    int64_t r = 0;
    file_enter(f);
    if (f->fd < 0)   /* closed by another thread since the caller asked */
        r = -sys_code(EBADF);
    else if (n > f->size - f->used || n >= f->size)
        r = file_drain(f);
    if (r == 0 && n >= f->size) {   /* (CPython's: as much as the buffer has room for goes past it) */
        r = file_write_some(f, data + start, n);
    } else if (r == 0) {
        memcpy(f->out + f->used, data + start, (size_t)n);
        f->used += n;
        r = n;
    }
    file_leave(f);
    return r;
}

/* -- a BufferedRandom's buffer ----------------------------------------------------------

   One buffer for what is read and what is written, as CPython's: a write into what was read ahead
   changes it there, and a seek inside it is a move. Under the lock of the Python object (io.py),
   which holds it over several of these. */

static int64_t random_buffer(sys_file *f, int64_t size)
{
    int64_t r = file_buffer(f, size);
    f->random = 1;
    f->at = sys_seek(f->fd, 0, 1);
    return r;
}

/* How many bytes are there to read, and how many of them the next line is: 0 where it does not end there */
static int64_t random_ahead(sys_file *f) { return f->have - f->pos; }
static int64_t random_line(sys_file *f)
{
    const char *p = f->out + f->pos;
    const char *end = f->have > f->pos ? (const char *)memchr(p, 10, (size_t)(f->have - f->pos)) : NULL;
    return end == NULL ? 0 : end - p + 1;
}

/* The next n of them, read */
static const char *random_take(sys_file *f, int64_t n)
{
    const char *p = f->out + f->pos;
    f->pos += n;
    return p;
}

/* What waits written, nothing ahead, the system's position where the program is: 0, or an error. [apart]:
   the caller moves that position by itself next. */
static int64_t random_settle(sys_file *f, int64_t apart)
{
    int64_t r = file_drain(f);
    if (r == 0 && f->raw != f->pos)
        r = random_move(f, f->pos - f->raw, 1);
    if (r < 0)
        return r;
    f->pos = f->raw = f->have = 0;
    if (apart)
        f->at = -1;
    return 0;
}

/* The buffer filled from where the program is, which has read what was there: how many bytes, 0 at the end */
static int64_t random_fill(sys_file *f)
{
    int64_t r = random_settle(f, 0);
    if (r == 0)
        r = sys_read_to(f->fd, f->out, 0, f->size);
    if (r > 0) {
        f->raw = f->have = r;
        if (f->at >= 0)
            f->at += r;
    }
    return r;
}

/* A seek to a place inside what was read ahead: the new position, or -1 where it is none */
static int64_t random_near(sys_file *f, int64_t offset, int64_t whence)
{
    int64_t here, move;
    if (whence == 2 || f->have <= f->pos || (whence == 0 && offset < 0))
        return -1;
    if (offset < -(INT64_C(1) << 62) || offset > INT64_C(1) << 62)
        return -1;
    if (f->at < 0 && random_move(f, 0, 1) < 0)
        return -1;
    here = f->at - (f->raw - f->pos);
    move = whence == 0 ? offset - here : offset;
    if (move < -f->pos || move > f->have - f->pos)
        return -1;
    f->pos += move;
    return here + move;
}

static int64_t random_seek(sys_file *f, int64_t offset, int64_t whence)
{
    int64_t r = file_drain(f);
    if (r < 0)
        return r;
    r = random_move(f, whence == 1 ? offset - (f->raw - f->pos) : offset, whence);
    if (r >= 0)
        f->pos = f->raw = f->have = 0;
    return r;
}

static int64_t random_tell(sys_file *f)
{
    int64_t r = random_move(f, 0, 1);
    if (r >= 0)
        r -= f->raw - f->pos;
    return r;
}

static int64_t random_put_now(sys_file *f, const char *data, int64_t n)
{
    if (f->fd < 0 || n > f->size - f->pos || n >= f->size)
        return 0;
    memcpy(f->out + f->pos, data, (size_t)n);
    if (!f->wrote) {   /* (after a write of nothing too, as CPython: a file opened to append shows it) */
        f->wrote = 1;
        f->from = f->pos;
        f->used = f->pos + n;
    } else {   /* (what is between the two is the file's own) */
        if (f->pos < f->from)
            f->from = f->pos;
        if (f->pos + n > f->used)
            f->used = f->pos + n;
    }
    f->pos += n;
    if (f->pos > f->have)
        f->have = f->pos;
    return 1;
}

/* data[start .. start + n) where the buffer has no room for it: how many bytes were taken */
static int64_t random_put(sys_file *f, const char *data, int64_t start, int64_t n)
{
    int64_t r = random_settle(f, 0);
    if (r < 0)
        return r;
    if (random_put_now(f, data + start, n))
        return n;
    r = file_write_some(f, data + start, n);
    if (r > 0 && f->at >= 0)
        f->at += r;
    return r;
}

/* -- files in memory (mmap) ------------------------------------------------------------

   A sys_map is one mapping; a sys_export is held by the views made of it (the collector frees it when no
   view is left). While one or the other is there, so is the record; the memory goes with map_close(), or with the
   map object: no view is left then, for each view holds it. An operation of the map object pins the memory. */

typedef struct sys_map sys_map;
typedef struct sys_export sys_export;
struct sys_map {
    char *at;            /* (NULL: closed, or never mapped) */
    char *base;          /* the same, until the memory is given back */
    int64_t length, offset;
    int64_t failed;      /* 1: longer than the file; 2: from past its end; 3: an empty file; below zero, an error */
    int64_t pins, exports, holders;
    int64_t shown;       /* an export was made of it */
    int fd;              /* (a descriptor of its own, or -1) */
#if defined(_WIN32)
    HANDLE mapping;
#endif
};

struct sys_export {
    sys_map *map;
    int64_t views;       /* not released yet; below 1, the map counts this record no more */
};

/* The numbers of this system: MAP_SHARED, MAP_PRIVATE, MAP_ANONYMOUS, MAP_POPULATE, MADV_HUGEPAGE, a page, the
   granularity. 0 (of advice, -1) where it has none */
static int64_t map_constant(int64_t which)
{
#if defined(_WIN32)
    SYSTEM_INFO info;
    GetSystemInfo(&info);
    switch (which) {
    case 0: return 1;
    case 1: return 2;
    case 4: return -1;
    case 5: return (int64_t)info.dwPageSize;
    case 6: return (int64_t)info.dwAllocationGranularity;
    default: return 0;
    }
#else
    switch (which) {
    case 0: return MAP_SHARED;
    case 1: return MAP_PRIVATE;
    case 2: return MAP_ANONYMOUS;
#if defined(MAP_POPULATE)
    case 3: return MAP_POPULATE;
#endif
#if defined(MADV_HUGEPAGE)
    case 4: return MADV_HUGEPAGE;
#else
    case 4: return -1;
#endif
    case 5: case 6: return (int64_t)sysconf(_SC_PAGESIZE);
    default: return 0;
    }
#endif
}

/* length 0: all of the file from offset on. shared: 1 a file's own bytes, 2 private ones; or a system's own flags, plus
   256 */
static sys_map *map_new(int64_t fd, int64_t length, int64_t shared, int64_t prot, int64_t offset)
{
    static sys_map no_memory;   /* (never freed: map_free() finds a holder more) */
    sys_map *m = (sys_map *)calloc(1, sizeof *m);
    if (m == NULL) {
        sys_enter();
        no_memory.failed = -sys_code(ENOMEM);
        no_memory.fd = -1;
        no_memory.holders += no_memory.holders == 0 ? 2 : 1;
        sys_leave();
        return &no_memory;
    }
    m->holders = 1;
    m->fd = -1;
    m->length = length;
    m->offset = offset;
#if defined(_WIN32)
    {
        HANDLE file = INVALID_HANDLE_VALUE;
        LARGE_INTEGER size;
        DWORD protect = shared == 2 ? PAGE_WRITECOPY : (prot & 2) ? PAGE_READWRITE : PAGE_READONLY;
        DWORD view = shared == 2 ? FILE_MAP_COPY : (prot & 2) ? FILE_MAP_WRITE : FILE_MAP_READ;
        int64_t end;
        if (fd >= 0) {
            file = (HANDLE)_get_osfhandle((int)fd);
            if (file == INVALID_HANDLE_VALUE) {
                m->failed = -sys_code(EBADF);
                return m;
            }
            if (GetFileSizeEx(file, &size)) {
                if (length == 0) {
                    if (size.QuadPart == 0)
                        m->failed = 3;
                    else if (offset >= size.QuadPart)
                        m->failed = 2;
                    m->length = size.QuadPart - offset;
                } else if (offset > size.QuadPart || size.QuadPart - offset < length) {
                    if (protect == PAGE_READONLY)   /* (else the file grows, as CPython's) */
                        m->failed = 1;
                }
            }
            m->fd = _dup((int)fd);
        } else if (length == 0) {
            m->failed = -sys_code(EINVAL);
        }
        if (m->failed != 0)
            return m;
        end = m->offset + m->length;
        m->mapping = CreateFileMappingW(file, NULL, protect, (DWORD)((uint64_t)end >> 32), (DWORD)end, NULL);
        if (m->mapping != NULL)
            m->base = (char *)MapViewOfFile(m->mapping, view, (DWORD)((uint64_t)offset >> 32), (DWORD)offset, (SIZE_T)m->length);
        if (m->base == NULL)
            m->failed = -65536 - (int64_t)GetLastError();
        m->at = m->base;
    }
#else
    {
        struct stat st;
        int flags = shared == 1 ? MAP_SHARED : shared == 2 ? MAP_PRIVATE : (int)(shared - 256);
        void *p;
        if (fd >= 0) {
            if (fstat((int)fd, &st) == 0 && S_ISREG(st.st_mode)) {
                if (length == 0) {
                    if (st.st_size == 0)
                        m->failed = 3;
                    else if (offset >= (int64_t)st.st_size)
                        m->failed = 2;
                    m->length = (int64_t)st.st_size - offset;
                } else if (offset > (int64_t)st.st_size || (int64_t)st.st_size - offset < length) {
                    m->failed = 1;
                }
                if (m->failed != 0)
                    return m;
            }
            m->fd = fcntl((int)fd, F_DUPFD_CLOEXEC, 0);
            if (m->fd < 0) {
                m->failed = sys_error();
                return m;
            }
        } else {
            flags |= MAP_ANONYMOUS;
        }
        if (m->length == 0) {   /* (Emscripten's mmap() takes it) */
            m->failed = -sys_code(EINVAL);
            return m;
        }
        p = mmap(NULL, (size_t)m->length, (int)prot, flags, m->fd, (off_t)offset);
        if (p == MAP_FAILED)
            m->failed = sys_error();
        else
            m->at = m->base = (char *)p;
    }
#endif
    return m;
}

static int64_t map_failed(sys_map *m) { return m->failed; }
static int64_t map_length(sys_map *m) { return m->length; }

/* Where the memory is, 24 bits at a time from the lowest on: a program's int may have 32 */
static int64_t map_address(sys_map *m, int64_t which)
{
    return (int64_t)(((uint64_t)(uintptr_t)m->base >> (24 * which)) & 0xffffff);
}

/* Holds the memory there until map_unpin(); 0: closed */
static int64_t map_pin(sys_map *m)
{
    int open;
    sys_enter();
    open = m->at != NULL;
    if (open)
        m->pins++;
    sys_leave();
    return open;
}

static void map_unpin(sys_map *m)
{
    sys_enter();
    m->pins--;
    sys_leave();
}

static int64_t map_exports(sys_map *m)
{
    int64_t n;
    sys_enter();
    n = m->exports;
    sys_leave();
    return n;
}

static void map_drop(sys_map *m)   /* (its memory: no lock is held, no one else has it) */
{
#if defined(_WIN32)
    if (m->base != NULL)
        UnmapViewOfFile(m->base);
    if (m->mapping != NULL)
        CloseHandle(m->mapping);
    m->mapping = NULL;
    if (m->fd >= 0)
        _close(m->fd);
#else
    if (m->base != NULL)
        munmap(m->base, (size_t)m->length);
    if (m->fd >= 0)
        close(m->fd);
#endif
    m->base = NULL;
    m->fd = -1;
}

/* 1 when it is closed (or was); 2: closed, and map_unmap() is left to do once no thread reads an item of a view that
   was released just now; 0 where views are left; -1 where another thread is in an operation of it */
static int64_t map_close(sys_map *m)
{
    int64_t r = 1;
    sys_enter();
    if (m->at == NULL) {
        if (m->base != NULL && m->shown)   /* (another thread's close() is in the wait, or an interrupt ended it) */
            r = 2;
        sys_leave();
        return r;
    }
    if (m->pins > 0)
        r = -1;
    else if (m->exports > 0)
        r = 0;
    else {
        m->at = NULL;
        if (m->shown)
            r = 2;
    }
    sys_leave();
    if (r == 1)
        map_drop(m);
    return r;
}

/* (once, of several close()) */
static void map_unmap(sys_map *m)
{
    int64_t mine;
    sys_enter();
    mine = m->shown;
    m->shown = 0;
    sys_leave();
    if (mine)
        map_drop(m);
}

static void map_let_go(sys_map *m)
{
    int last;
    sys_enter();
    last = --m->holders == 0;
    sys_leave();
    if (last) {
        map_drop(m);
        free(m);
    }
}

static void map_free(sys_map *m)
{
    if (m != NULL)
        map_let_go(m);
}

/* NULL: closed, or no memory is left */
static sys_export *export_new(sys_map *m)
{
    sys_export *e = (sys_export *)malloc(sizeof *e);
    if (e == NULL)
        return NULL;
    sys_enter();
    if (m->at == NULL) {
        sys_leave();
        free(e);
        return NULL;
    }
    m->exports++;
    m->shown = 1;
    m->holders++;
    sys_leave();
    e->map = m;
    e->views = 1;
    return e;
}

static void export_free(sys_export *e)
{
    if (e == NULL)
        return;
    sys_enter();
    if (e->views > 0)
        e->map->exports--;
    sys_leave();
    map_let_go(e->map);
    free(e);
}

/* A view of it made from another (1), or released (-1): with the last, close() has nothing to collect for, and no
   more are made (0) */
static int64_t export_count(sys_export *e, int64_t more)
{
    int64_t r = 0;
    if (e == NULL)   /* (no memory was left for it) */
        return 0;
    sys_enter();
    if (e->views > 0) {
        r = 1;
        e->views += more;
        if (e->views == 0)
            e->map->exports--;
    }
    sys_leave();
    return r;
}

/* (What follows is of a pinned map, the places tested.) Where the n bytes are in [start, stop), the first or the last; -1 */
static int64_t map_find(sys_map *m, const char *part, int64_t n, int64_t start, int64_t stop, int64_t last)
{
    int64_t i;
    if (stop - start < n)
        return -1;
    if (n == 0)
        return last ? stop : start;
    if (last) {
        for (i = stop - n; i >= start; i--)
            if (m->at[i] == part[0] && memcmp(m->at + i, part, (size_t)n) == 0)
                return i;
        return -1;
    }
    for (i = start; i <= stop - n; i++) {
        const char *p = (const char *)memchr(m->at + i, part[0], (size_t)(stop - n - i + 1));
        if (p == NULL)
            return -1;
        i = (int64_t)(p - m->at);
        if (memcmp(p, part, (size_t)n) == 0)
            return i;
    }
    return -1;
}

static int64_t map_move(sys_map *m, int64_t to, int64_t from, int64_t n)
{
    memmove(m->at + to, m->at + from, (size_t)n);
    return 0;
}

static int64_t map_flush(sys_map *m, int64_t start, int64_t n)
{
#if defined(_WIN32)
    return FlushViewOfFile(m->at + start, (SIZE_T)n) ? 0 : -65536 - (int64_t)GetLastError();
#else
    return msync(m->at + start, (size_t)n, MS_SYNC) == 0 ? 0 : sys_error();
#endif
}

static int64_t map_advise(sys_map *m, int64_t advice, int64_t start, int64_t n)
{
#if defined(_WIN32)
    (void)m; (void)advice; (void)start; (void)n;
    return -sys_code(EINVAL);
#elif defined(__EMSCRIPTEN__)   /* (the memory is there whatever is advised) */
    (void)m; (void)start; (void)n;
    return advice >= 0 && advice <= 4 ? 0 : -sys_code(EINVAL);
#else
    return madvise(m->at + start, (size_t)n, (int)advice) == 0 ? 0 : sys_error();
#endif
}

/* The file's size now */
static int64_t map_size(sys_map *m)
{
#if defined(_WIN32)
    LARGE_INTEGER size;
    if (m->fd < 0)
        return -sys_code(EBADF);
    return GetFileSizeEx((HANDLE)_get_osfhandle(m->fd), &size) ? size.QuadPart : -65536 - (int64_t)GetLastError();
#else
    struct stat st;
    if (m->fd < 0)
        return -sys_code(EBADF);
    return fstat(m->fd, &st) == 0 ? (int64_t)st.st_size : sys_error();
#endif
}
""")

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
