# SPDX-License-Identifier: MIT AND PSF-2.0
"""os: the operating system: the environment, directories, files by path and by descriptor.

What is not here, each a compile error at its name: processes (fork, exec*, spawn*, system, popen,
wait*, kill), users and groups, dir_fd=, bytes paths (and environb, fsencode's other uses), extended
attributes, terminals but get_terminal_size(). A stat_result is an object, not a tuple; the
environment's keys(), values() and items() are lists, taken when they are called.

The docstrings and the behaviour are CPython 3.14's Lib/os.py and Modules/posixmodule.c. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; str
paths alone; walk() by a list of what is left; scandir() reads the directory whole when it is called.
"""

from collections.abc import Callable, Iterator
from types import TracebackType
from typing import Final

from io import open as fdopen
from os import path as path
from os.path import altsep as altsep
from os.path import curdir as curdir
from os.path import defpath as defpath
from os.path import devnull as devnull
from os.path import extsep as extsep
from os.path import pardir as pardir
from os.path import pathsep as pathsep
from os.path import sep as sep
from snakehead_files import EINTR, StrPath, check_signals, decode_name, encode_path, os_error, path_error, taken, two_path_error
from snakehead_files import PathLike as PathLike
from snakehead_files import fspath as fspath
from snakehead_osbase import environ as environ
from snakehead_osbase import getcwd as getcwd
from snakehead_osbase import lstat as lstat
from snakehead_osbase import on_windows
from snakehead_osbase import put
from snakehead_osbase import remove as _unset
from snakehead_osbase import readlink as readlink
from snakehead_osbase import stat as stat
from snakehead_osbase import stat_result as stat_result
from snakehead_system import lib

__all__ = ["DirEntry", "F_OK", "O_APPEND", "O_BINARY", "O_CLOEXEC", "O_CREAT", "O_DIRECTORY", "O_EXCL", "O_NOFOLLOW",
           "O_NONBLOCK", "O_RDONLY", "O_RDWR", "O_TRUNC", "O_WRONLY", "PathLike", "R_OK", "SEEK_CUR", "SEEK_END",
           "SEEK_SET", "ScandirIterator", "W_OK", "X_OK", "_exit", "access", "altsep", "chdir", "chmod", "close",
           "cpu_count", "curdir", "defpath", "devnull", "dup", "environ", "extsep", "fdopen", "fsdecode", "fsencode",
           "fspath", "fstat", "fsync", "ftruncate", "get_terminal_size", "getcwd", "getenv", "getpid", "getppid",
           "isatty", "linesep", "link", "listdir", "lseek", "lstat", "makedirs", "mkdir", "name", "open", "pardir",
           "path", "pathsep", "pipe", "pread", "putenv", "pwrite", "read", "readlink", "remove", "removedirs", "rename", "renames",
           "replace", "rmdir", "scandir", "sep", "stat", "stat_result", "strerror", "symlink", "terminal_size",
           "umask", "unlink", "unsetenv", "urandom", "utime", "walk", "write"]

name = "nt" if on_windows else "posix"
linesep = "\r\n" if on_windows else "\n"

F_OK: Final = 0
X_OK: Final = 1
W_OK: Final = 2
R_OK: Final = 4

SEEK_SET: Final = 0
SEEK_CUR: Final = 1
SEEK_END: Final = 2


O_RDONLY = lib.sys_open_flag(0)
O_WRONLY = lib.sys_open_flag(1)
O_RDWR = lib.sys_open_flag(2)
O_APPEND = lib.sys_open_flag(3)
O_CREAT = lib.sys_open_flag(4)
O_EXCL = lib.sys_open_flag(5)
O_TRUNC = lib.sys_open_flag(6)
O_NONBLOCK = lib.sys_open_flag(7)    # (these are 0 on Windows, where CPython has no such names)
O_CLOEXEC = lib.sys_open_flag(8)
O_NOFOLLOW = lib.sys_open_flag(9)
O_DIRECTORY = lib.sys_open_flag(10)
O_BINARY = lib.sys_open_flag(11)     # (0 but on Windows)


# -- directories -----------------------------------------------------------------------------


def chdir(path: StrPath) -> None:
    """Change the current working directory to the specified path."""
    p = fspath(path)
    r = lib.sys_chdir(encode_path(p))
    if r < 0:
        raise path_error(r, p)


def mkdir(path: StrPath, mode: int = 0o777) -> None:
    """Create a directory."""
    p = fspath(path)
    r = lib.sys_mkdir(encode_path(p), mode)
    if r < 0:
        raise path_error(r, p)


def makedirs(name: StrPath, mode: int = 0o777, exist_ok: bool = False) -> None:
    """makedirs(name [, mode=0o777][, exist_ok=False])

    Super-mkdir; create a leaf directory and all intermediate ones.  Works like
    mkdir, except that any intermediate path segment (not just the rightmost)
    will be created if it does not exist. If the target directory already
    exists, raise an OSError if exist_ok is False. Otherwise no exception is
    raised.  This is recursive.
    """
    p = fspath(name)
    head, tail = path.split(p)
    if not tail:
        head, tail = path.split(head)
    if head and tail and not path.exists(head):
        try:
            makedirs(head, exist_ok=exist_ok)
        except FileExistsError:
            # Defeats race condition when another thread created the path
            pass
        if tail == curdir:   # xxx/newdir/. exists if xxx/newdir exists
            return
    try:
        mkdir(p, mode)
    except OSError:
        # Cannot rely on checking for EEXIST, since the operating system
        # could give priority to other errors like EACCES or EROFS
        if not exist_ok or not path.isdir(p):
            raise


def rmdir(path: StrPath) -> None:
    """Remove a directory."""
    p = fspath(path)
    r = lib.sys_rmdir(encode_path(p))
    if r < 0:
        raise path_error(r, p)


def removedirs(name: StrPath) -> None:
    """removedirs(name)

    Super-rmdir; remove a leaf directory and all empty intermediate
    ones.  Works like rmdir except that, if the leaf directory is
    successfully removed, directories corresponding to rightmost path
    segments will be pruned away until either the whole path is
    consumed or an error occurs.  Errors during this latter phase are
    ignored -- they generally mean that a directory was not empty.
    """
    rmdir(name)
    head, tail = path.split(name)
    if not tail:
        head, tail = path.split(head)
    while head and tail:
        try:
            rmdir(head)
        except OSError:
            break
        head, tail = path.split(head)


def _entries(p: str) -> tuple[str, list[str]]:
    """The names in a directory, and a letter for each: what the system says it is."""
    encoded = encode_path(p)
    n = lib.sys_listdir(encoded)
    while n == EINTR:
        check_signals()
        n = lib.sys_listdir(encoded)
    if n < 0:
        raise path_error(n, p)
    names = decode_name(taken(n)).split("\0")
    return names.pop(0), names


def listdir(path: StrPath | None = None) -> list[str]:
    """Return a list containing the names of the files in the directory.

    The list is in arbitrary order.  It does not include the special
    entries '.' and '..' even if they are present in the directory.
    """
    return _entries("." if path is None else fspath(path))[1]


class DirEntry:
    """What scandir() gives for each name in a directory."""

    def __init__(self, directory: str, name: str, kind: str) -> None:
        self.name = name
        self.path = path.join(directory, name)
        self._kind = kind

    def __repr__(self) -> str:
        return f"<DirEntry {self.name!r}>"

    def __fspath__(self) -> str:
        """Returns the path for the entry."""
        return self.path

    def is_dir(self, *, follow_symlinks: bool = True) -> bool:
        """Return True if the entry is a directory; cached per entry."""
        if self._kind == "u" or (follow_symlinks and self._kind == "l"):
            return path.isdir(self.path) if follow_symlinks else _kind_of(self.path) == 0o040000
        return self._kind == "d"

    def is_file(self, *, follow_symlinks: bool = True) -> bool:
        """Return True if the entry is a file; cached per entry."""
        if self._kind == "u" or (follow_symlinks and self._kind == "l"):
            return path.isfile(self.path) if follow_symlinks else _kind_of(self.path) == 0o100000
        return self._kind == "f"

    def is_junction(self) -> bool:
        """Return True if the entry is a junction; cached per entry."""
        return path.isjunction(self.path)

    def is_symlink(self) -> bool:
        """Return True if the entry is a symbolic link; cached per entry."""
        return path.islink(self.path) if self._kind == "u" else self._kind == "l"

    def stat(self, *, follow_symlinks: bool = True) -> stat_result:
        """Return stat_result object for the entry; cached per entry."""
        return stat(self.path, follow_symlinks=follow_symlinks)

    def inode(self) -> int:
        """Return inode of the entry; cached per entry."""
        return lstat(self.path).st_ino


def _kind_of(p: str) -> int:
    try:
        return lstat(p).st_mode & 0o170000
    except OSError:
        return 0


class ScandirIterator:
    """The entries of a directory: iterated, and closed by `with`."""

    def __init__(self, entries: list[DirEntry]) -> None:
        self._entries = entries
        self._next = 0

    def __iter__(self) -> "ScandirIterator":
        return self

    def __next__(self) -> DirEntry:
        if self._next >= len(self._entries):
            raise StopIteration
        self._next += 1
        return self._entries[self._next - 1]

    def close(self) -> None:
        self._entries = []

    def __enter__(self) -> "ScandirIterator":
        return self

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        self.close()


def scandir(path: StrPath | None = None) -> ScandirIterator:
    """Return an iterator of DirEntry objects for given path.

    path can be specified as either str, bytes, or a path-like object.  If path
    is bytes, the names of yielded DirEntry objects will also be bytes; in
    all other circumstances they will be str.

    If path is None, uses the path='.'.
    """
    p = "." if path is None else fspath(path)
    kinds, names = _entries(p)
    return ScandirIterator([DirEntry(p, names[i], kinds[i]) for i in range(len(names))])


class _Place:
    """A directory walk() has still to list, or one listed whose names wait (topdown false)."""

    def __init__(self, path: str, listed: tuple[str, list[str], list[str]] | None) -> None:
        self.path = path
        self.listed = listed


def walk(top: StrPath, topdown: bool = True, onerror: Callable[[OSError], None] | None = None,
         followlinks: bool = False) -> Iterator[tuple[str, list[str], list[str]]]:
    """Directory tree generator.

    For each directory in the directory tree rooted at top (including top
    itself, but excluding '.' and '..'), yields a 3-tuple

        dirpath, dirnames, filenames

    dirpath is a string, the path to the directory.  dirnames is a list of
    the names of the subdirectories in dirpath (including symlinks to directories,
    and excluding '.' and '..').
    filenames is a list of the names of the non-directory files in dirpath.
    Note that the names in the lists are just names, with no path components.
    To get a full path (which begins with top) to a file or directory in
    dirpath, do os.path.join(dirpath, name).

    If optional arg 'topdown' is true or not specified, the triple for a
    directory is generated before the triples for any of its subdirectories
    (directories are generated top down).  If topdown is false, the triple
    for a directory is generated after the triples for all of its
    subdirectories (directories are generated bottom up).

    When topdown is true, the caller can modify the dirnames list in-place
    (e.g., via del or slice assignment), and walk will only recurse into the
    subdirectories whose names remain in dirnames; this can be used to prune the
    search, or to impose a specific order of visiting.  Modifying dirnames when
    topdown is false has no effect on the behavior of os.walk(), since the
    directories in dirnames have already been generated by the time dirnames
    itself is generated. No matter the value of topdown, the list of
    subdirectories is retrieved before the tuples for the directory and its
    subdirectories are generated.

    By default errors from the os.scandir() call are ignored.  If
    optional arg 'onerror' is specified, it should be a function; it
    will be called with one argument, an OSError instance.  It can
    report the error to continue with the walk, or raise the exception
    to abort the walk.  Note that the filename is available as the
    filename attribute of the exception object.
    """
    # the directories left, the next one last; one whose own triple waits with it
    left: list[_Place] = [_Place(fspath(top), None)]
    while left:
        place = left.pop()
        here = place.path
        listed = place.listed
        if listed is not None:
            yield listed
            continue
        dirs: list[str] = []
        files: list[str] = []
        below: list[str] = []
        kinds = ""
        names: list[str] = []
        failed = False
        try:
            kinds, names = _entries(here)
        except OSError as e:
            failed = True
            if onerror is not None:
                onerror(e)
        if failed:
            continue
        for i, entry in enumerate(names):
            if kinds[i] == "f":   # (most are: no DirEntry for them)
                files.append(entry)
                continue
            found = DirEntry(here, entry, kinds[i])
            if found.is_dir():
                dirs.append(found.name)
                if not topdown and (followlinks or not found.is_symlink()):
                    below.append(found.path)
            else:
                files.append(found.name)
        if topdown:
            yield here, dirs, files
            for child in reversed(dirs):
                p = path.join(here, child)
                if followlinks or not path.islink(p):
                    left.append(_Place(p, None))
        else:
            left.append(_Place(here, (here, dirs, files)))
            for p in reversed(below):
                left.append(_Place(p, None))


# -- files by their paths ----------------------------------------------------------------------


def unlink(path: StrPath) -> None:
    """Remove a file (same as remove())."""
    p = fspath(path)
    r = lib.sys_unlink(encode_path(p))
    if r < 0:
        raise path_error(r, p)


def remove(path: StrPath) -> None:
    """Remove a file (same as unlink())."""
    unlink(path)


def rename(src: StrPath, dst: StrPath) -> None:
    """Rename a file or directory."""
    a = fspath(src)
    b = fspath(dst)
    r = lib.sys_rename(encode_path(a), encode_path(b), 0)
    if r < 0:
        raise two_path_error(r, a, b)


def replace(src: StrPath, dst: StrPath) -> None:
    """Rename a file or directory, overwriting the destination."""
    a = fspath(src)
    b = fspath(dst)
    r = lib.sys_rename(encode_path(a), encode_path(b), 1)
    if r < 0:
        raise two_path_error(r, a, b)


def renames(old: StrPath, new: StrPath) -> None:
    """renames(old, new)

    Super-rename; create directories as necessary and delete any left
    empty.  Works like rename, except creation of any intermediate
    directories needed to make the new pathname good is attempted
    first.  After the rename, directories corresponding to rightmost
    path segments of the old name will be pruned until either the
    whole path is consumed or a nonempty directory is found.
    """
    head, tail = path.split(new)
    if head and tail and not path.exists(head):
        makedirs(head)
    rename(old, new)
    head, tail = path.split(old)
    if head and tail:
        try:
            removedirs(head)
        except OSError:
            pass


def link(src: StrPath, dst: StrPath) -> None:
    """Create a hard link to a file."""
    a = fspath(src)
    b = fspath(dst)
    r = lib.sys_link(encode_path(a), encode_path(b))
    if r < 0:
        raise two_path_error(r, a, b)


def symlink(src: StrPath, dst: StrPath, target_is_directory: bool = False) -> None:
    """Create a symbolic link pointing to src named dst.

    target_is_directory is required on Windows if the target is to be
    interpreted as a directory.  (On Windows, symlink requires
    Windows 6.0 or greater, and raises a NotImplementedError otherwise.)
    target_is_directory is ignored on non-Windows platforms.
    """
    a = fspath(src)
    b = fspath(dst)
    directory = target_is_directory or (on_windows and path.isdir(path.join(path.dirname(b), a)))
    r = lib.sys_symlink(encode_path(a), encode_path(b), 1 if directory else 0)
    if r < 0:
        raise two_path_error(r, a, b)


def chmod(path: StrPath, mode: int) -> None:
    """Change the access permissions of a file."""
    p = fspath(path)
    r = lib.sys_chmod(encode_path(p), mode)
    if r < 0:
        raise path_error(r, p)


def access(path: StrPath, mode: int) -> bool:
    """Use the real uid/gid to test for access to a path."""
    return lib.sys_access(encode_path(fspath(path)), mode) != 0


def utime(path: StrPath, times: tuple[float, float] | None = None, *, ns: tuple[int, int] | None = None) -> None:
    """Set the access and modified time of path.

    If times is not None, it must be a tuple (atime, mtime);
        atime and mtime should be expressed as float seconds since the epoch.
    If ns is specified, it must be a tuple (atime_ns, mtime_ns);
        atime_ns and mtime_ns should be expressed as integer nanoseconds
        since the epoch.
    If times is None and ns is unspecified, utime uses the current time.
    Specifying tuples for both times and ns is an error.
    """
    p = fspath(path)
    if times is not None and ns is not None:
        raise ValueError("utime: you may specify either 'times' or 'ns' but not both")
    if ns is not None:
        r = lib.sys_utime(encode_path(p), ns[0], ns[1], 0)
    elif times is not None:
        r = lib.sys_utime(encode_path(p), _nanoseconds(times[0]), _nanoseconds(times[1]), 0)
    else:
        r = lib.sys_utime(encode_path(p), 0, 0, 1)
    if r < 0:
        raise path_error(r, p)


def _nanoseconds(seconds: float) -> int:
    whole = int(seconds // 1.0)
    return whole * 1000000000 + int((seconds - float(whole)) * 1e9)


# -- descriptors --------------------------------------------------------------------------------


def fstat(fd: int) -> stat_result:
    """Perform a stat system call on the given file descriptor.

    Like stat(), but for an open file descriptor.
    Equivalent to os.stat(fd).
    """
    return stat(fd)


def open(path: StrPath, flags: int, mode: int = 0o777) -> int:
    """Open a file for low level IO.  Returns a file descriptor (integer)."""
    p = fspath(path)
    encoded = encode_path(p)
    r = lib.sys_open_as(encoded, flags, mode)
    while r == EINTR:
        check_signals()
        r = lib.sys_open_as(encoded, flags, mode)
    if r < 0:
        raise path_error(r, p)
    return r


def close(fd: int) -> None:
    """Close a file descriptor."""
    r = lib.sys_close(fd)
    if r < 0:
        raise os_error(r)


def read(fd: int, length: int, /) -> bytes:
    """Read from a file descriptor.  Returns a bytes object."""
    waits = lib.sys_check(fd)
    n = lib.sys_read(fd, length, 1 if waits > 0 else 0)
    while n == EINTR:
        check_signals()
        n = lib.sys_read(fd, length, 1 if waits > 0 else 0)
    if n < 0:
        raise os_error(n)
    return taken(n)


def write(fd: int, data: bytes, /) -> int:
    """Write a bytes object to a file descriptor."""
    n = lib.sys_write_fd(fd, data, len(data))
    while n == EINTR:
        check_signals()
        n = lib.sys_write_fd(fd, data, len(data))
    if n < 0:
        raise os_error(n)
    if n < len(data):
        check_signals()   # (interrupted after some of them)
    return n


def pread(fd: int, length: int, offset: int, /) -> bytes:
    """Read a number of bytes from a file descriptor starting at a particular offset.

    Read length bytes from file descriptor fd, starting at offset bytes from
    the beginning of the file.  The file offset remains unchanged."""
    if on_windows:
        raise AttributeError("module 'os' has no attribute 'pread'")
    n = lib.sys_pread(fd, length, offset)
    while n == EINTR:
        check_signals()
        n = lib.sys_pread(fd, length, offset)
    if n < 0:
        raise os_error(n)
    return taken(n)


def pwrite(fd: int, data: bytes, offset: int, /) -> int:
    """Write bytes to a file descriptor starting at a particular offset.

    Write buffer to fd, starting at offset bytes from the beginning of
    the file.  Returns the number of bytes written.  Does not change the
    current file offset."""
    if on_windows:
        raise AttributeError("module 'os' has no attribute 'pwrite'")
    n = lib.sys_pwrite(fd, data, len(data), offset)
    while n == EINTR:
        check_signals()
        n = lib.sys_pwrite(fd, data, len(data), offset)
    if n < 0:
        raise os_error(n)
    return n


def lseek(fd: int, position: int, whence: int, /) -> int:
    """Set the position of a file descriptor.  Return the new position.

    The return value is the number of bytes relative to the beginning of the
    file."""
    r = lib.sys_seek(fd, position, whence)
    if r < 0:
        raise os_error(r)
    return r


def fsync(fd: int) -> None:
    """Force write of fd to disk."""
    r = lib.sys_fsync(fd)
    if r < 0:
        raise os_error(r)


def ftruncate(fd: int, length: int, /) -> None:
    """Truncate a file, specified by file descriptor, to a specific length."""
    r = lib.sys_truncate(fd, length)
    if r < 0:
        raise os_error(r)


def isatty(fd: int, /) -> bool:
    """Return True if the fd is connected to a terminal."""
    return lib.sys_isatty(fd) != 0


def dup(fd: int, /) -> int:
    """Return a duplicate of a file descriptor."""
    r = lib.sys_dup(fd)
    if r < 0:
        raise os_error(r)
    return r


def pipe() -> tuple[int, int]:
    """Create a pipe.

    Returns a tuple of two file descriptors:
      (read_fd, write_fd)
    """
    r = lib.sys_pipe()
    if r < 0:
        raise os_error(r)
    return r >> 32, r & 0xFFFFFFFF


# -- the process -----------------------------------------------------------------------------------


def getenv(key: str, default: str | None = None) -> str | None:
    """Get an environment variable, return None if it doesn't exist.
    The optional second argument can specify an alternate default.
    key, default and the result are str."""
    return environ.get(key, default)


def putenv(name: str, value: str, /) -> None:
    """Change or add an environment variable."""
    put(name, value)


def unsetenv(name: str, /) -> None:
    """Delete an environment variable."""
    _unset(name)


def getpid() -> int:
    """Return the current process id."""
    return lib.sys_pid(0)


def getppid() -> int:
    """Return the parent's process id."""
    return lib.sys_pid(1)


def umask(mask: int, /) -> int:
    """Set the current numeric umask and return the previous umask."""
    return lib.sys_umask(mask)


def urandom(size: int, /) -> bytes:
    """Return a bytes object containing random bytes suitable for cryptographic use."""
    if size < 0:
        raise ValueError("negative argument not allowed")
    n = lib.sys_random(size)
    if n < 0:
        raise os_error(n)
    return taken(n)


def cpu_count() -> int | None:
    """Return the number of logical CPUs in the system.

    Return None if indeterminable."""
    n = lib.sys_cpus()
    return n if n > 0 else None


def strerror(code: int, /) -> str:
    """Translate an error code to a message string."""
    return taken(lib.sys_strerror(-code)).decode("utf-8", "replace")


class terminal_size:
    """A tuple of (columns, lines) for holding terminal window size"""

    def __init__(self, size: tuple[int, int]) -> None:
        self.columns, self.lines = size

    def __repr__(self) -> str:
        return f"os.terminal_size(columns={self.columns}, lines={self.lines})"


def get_terminal_size(fd: int = 1, /) -> terminal_size:
    """Return the size of the terminal window as (columns, lines)."""
    r = lib.sys_terminal(fd)
    if r < 0:
        raise os_error(r)
    return terminal_size((r >> 32, r & 0xFFFFFFFF))


def fsencode(filename: StrPath) -> bytes:
    """Encode filename (an os.PathLike, bytes, or str) to the filesystem
    encoding with 'surrogateescape' error handler, return bytes unchanged.
    On Windows, use 'strict' error handler if the file system encoding is
    'mbcs' (which is the default encoding).
    """
    p = fspath(filename)
    return p.encode("utf-8", "surrogatepass") if on_windows else p.encode("utf-8", "surrogateescape")


def fsdecode(filename: StrPath) -> str:
    """Decode filename (an os.PathLike, bytes, or str) from the filesystem
    encoding with 'surrogateescape' error handler, return str unchanged. On
    Windows, use 'strict' error handler if the file system encoding is
    'mbcs' (which is the default encoding).

    Snakehead: a str or an os.PathLike."""
    return fspath(filename)


def _exit(status: int) -> None:
    """Exit to the system with specified status, without normal exit processing."""
    lib.sys_exit_now(status)
