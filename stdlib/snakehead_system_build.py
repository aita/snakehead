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
    int64_t sys_exit_now(int64_t status);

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
#define _CRT_RAND_S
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
#include <process.h>
#include <tlhelp32.h>
#include <wchar.h>
#define SYS_THREAD __declspec(thread)
#else
#include <dirent.h>
#include <poll.h>
#include <pthread.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__) || defined(__EMSCRIPTEN__)
#include <sys/random.h>
#endif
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

/* -- os ------------------------------------------------------------------------------- */

/* errno's constants, in the order of stdlib/errno.py */
static int64_t sys_errno(int64_t which)
{
    static const int numbers[] = {
        EPERM, ENOENT, ESRCH, EINTR, EIO, ENXIO, E2BIG, ENOEXEC, EBADF, ECHILD, EAGAIN, ENOMEM, EACCES,
        EFAULT, EBUSY, EEXIST, EXDEV, ENODEV, ENOTDIR, EISDIR, EINVAL, ENFILE, EMFILE, ENOTTY, EFBIG,
        ENOSPC, ESPIPE, EROFS, EMLINK, EPIPE, EDOM, ERANGE, EDEADLK, ENAMETOOLONG, ENOLCK, ENOSYS,
        ENOTEMPTY, EILSEQ, EWOULDBLOCK, EINPROGRESS, EALREADY, ENOTSOCK, EDESTADDRREQ, EMSGSIZE,
        EPROTOTYPE, ENOPROTOOPT, EPROTONOSUPPORT, EOPNOTSUPP, EAFNOSUPPORT, EADDRINUSE, EADDRNOTAVAIL,
        ENETDOWN, ENETUNREACH, ENETRESET, ECONNABORTED, ECONNRESET, ENOBUFS, EISCONN, ENOTCONN, ETIMEDOUT,
        ECONNREFUSED, ELOOP, EHOSTUNREACH, ECANCELED, EOVERFLOW, ENOTSUP, EPROTO, EIDRM, ENOMSG
    };
    return which >= 0 && which < (int64_t)(sizeof numbers / sizeof numbers[0]) ? numbers[which] : -1;
}

/* The thread's buffer given n bytes of text */
static int64_t sys_give(const char *text, size_t n)
{
    if (sys_room(n) == NULL)
        return -ENOMEM;
    memcpy(sys_bytes, text, n);
    return (int64_t)n;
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
        if (w == NULL) return -ENOMEM; \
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
        failed = -ENOMEM;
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
static int64_t sys_final_path(const char *path)
{
    wchar_t out[32768], *w = sys_wide(path), *p = out;
    int64_t r;
    DWORD n = 0;
    HANDLE h;
    if (w == NULL)
        return -ENOMEM;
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
        return -ENOMEM;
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
        return -EINVAL;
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
        return -ENOMEM;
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
        return -ENOMEM;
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
        return -ENOMEM;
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
        return -EBADF;
    if (GetFileType((HANDLE)h) != FILE_TYPE_DISK) {
        memset(sys_stats, 0, sizeof sys_stats);
        sys_stats[0] = GetFileType((HANDLE)h) == FILE_TYPE_CHAR ? _S_IFCHR : 0010000;
        return 0;
    }
    return sys_stat_handle((HANDLE)h, NULL);
}

/* The names in a directory: for each a letter (d a directory, f a file, l a link), the name, a NUL */
static int64_t sys_listdir(const char *path)
{
    WIN32_FIND_DATAW d;
    HANDLE h;
    char *all = NULL;
    size_t used = 0, room = 0, n = strlen(path);
    int64_t r = 0;
    wchar_t *w;
    char *pattern = (char *)malloc(n + 5);
    if (pattern == NULL)
        return -ENOMEM;
    memcpy(pattern, path, n);
    if (n > 0 && path[n - 1] != '/' && path[n - 1] != '\\' && path[n - 1] != ':')
        pattern[n++] = '\\';
    memcpy(pattern + n, "*.*", 4);
    w = sys_wide(pattern);
    free(pattern);
    if (w == NULL)
        return -ENOMEM;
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
                r = -ENOMEM;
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
        return -ENOMEM;
    for (i = 0; i < n; i += 4) {   /* (rand_s: the system's generator, without another library) */
        unsigned v = 0;
        if (rand_s(&v) != 0)
            return -EIO;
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
            return -ENOMEM;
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
            return -ENOMEM;
        r = readlink(path, sys_bytes, n);
        if (r < 0)
            return sys_error();
        if ((size_t)r < n)
            return (int64_t)r;
    }
}
static int64_t sys_final_path(const char *path) { (void)path; return -ENOSYS; }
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
static int64_t sys_listdir(const char *path)
{
    char *all = NULL;
    size_t used = 0, room = 0;
    int64_t r = 0;
    struct dirent *e;
    DIR *d = opendir(path);
    if (d == NULL)
        return sys_error();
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
                r = -ENOMEM;
                break;
            }
            all = more;
        }
        all[used++] = e->d_type == DT_DIR ? 'd' : e->d_type == DT_REG ? 'f' : e->d_type == DT_LNK ? 'l' : e->d_type == DT_UNKNOWN ? 'u' : 'o';
        memcpy(all + used, e->d_name, n + 1);
        used += n + 1;
    }
    closedir(d);
    if (r == 0)
        r = used > 0 ? sys_give(all, used) : 0;
    free(all);
    return r;
}

static int64_t sys_fsync(int64_t fd) { return fsync((int)fd) < 0 ? sys_error() : 0; }
static int64_t sys_dup(int64_t fd) { int r = fcntl((int)fd, F_DUPFD_CLOEXEC, 0); return r < 0 ? sys_error() : r; }
static int64_t sys_pipe(void)
{
    int f[2];
    if (pipe(f) < 0)
        return sys_error();
    (void)fcntl(f[0], F_SETFD, FD_CLOEXEC);
    (void)fcntl(f[1], F_SETFD, FD_CLOEXEC);
    return ((int64_t)f[0] << 32) | (int64_t)f[1];
}
static int64_t sys_umask(int64_t mask) { return (int64_t)umask((mode_t)mask); }
static int64_t sys_pid(int64_t parent) { return (int64_t)(parent ? getppid() : getpid()); }

static int64_t sys_random(int64_t n)
{
    int64_t at = 0;
    if (sys_room((size_t)n) == NULL)
        return -ENOMEM;
    while (at < n) {   /* (getentropy gives 256 bytes at most) */
        int64_t k = n - at < 256 ? n - at : 256;
        if (getentropy(sys_bytes + at, (size_t)k) < 0)
            return sys_error();
        at += k;
    }
    return n;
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
static int64_t sys_write_fd(int64_t fd, const char *data, int64_t n) { return sys_write(fd, data, n); }

/* os._exit(): nothing of the program's runs */
static int64_t sys_exit_now(int64_t status) { _exit((int)status); return 0; }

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
