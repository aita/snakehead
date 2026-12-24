# SPDX-License-Identifier: MIT AND PSF-2.0
"""Utility functions for copying and archiving files and directory trees.

This is CPython 3.14's Lib/shutil.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; paths are strs or PathLike, and a function that gives its destination back
gives its str; follow_symlinks may be positional; Error holds the text of its reasons; no archives, chown() or
extended attributes. rmtree() removes the tree in C and calls onexc for what failed after it.
"""

import fnmatch
import os
import stat
import sys
from collections.abc import Callable
from typing import BinaryIO, TextIO, overload

from snakehead_files import EINTR, StrPath, check_signals, decode_name, encode_path, os_error, path_error, taken, two_path_error
from snakehead_system import lib

# (CPython's on POSIX)
_BUFSIZE = 256 * 1024

__all__ = ["Error", "SameFileError", "SpecialFileError", "copy", "copy2", "copyfile", "copyfileobj", "copymode", "copystat",
           "copytree", "disk_usage", "get_terminal_size", "ignore_patterns", "move", "rmtree", "usage", "which"]


class Error(OSError):
    pass


class SameFileError(Error):
    """Raised when source and destination are the same file."""


class SpecialFileError(OSError):
    """Raised when trying to do a kind of operation (e.g. copying) which is
    not supported on a special file (e.g. a named pipe)"""


@overload
def copyfileobj(fsrc: BinaryIO, fdst: BinaryIO, length: int = 0) -> None: ...
@overload
def copyfileobj(fsrc: TextIO, fdst: TextIO, length: int = 0) -> None: ...
def copyfileobj(fsrc: BinaryIO | TextIO, fdst: BinaryIO | TextIO, length: int = 0) -> None:
    """copy data from file-like object fsrc to file-like object fdst"""
    if not length:
        length = _BUFSIZE
    if isinstance(fsrc, TextIO) and isinstance(fdst, TextIO):
        text = fsrc.read(length)
        while text:
            fdst.write(text)
            text = fsrc.read(length)
    elif isinstance(fsrc, BinaryIO) and isinstance(fdst, BinaryIO):
        data = fsrc.read(length)
        while data:
            fdst.write(data)
            data = fsrc.read(length)


def _samefile(src: str, dst: str) -> bool:
    try:
        return os.path.samefile(src, dst)
    except OSError:
        return False


def copyfile(src: StrPath, dst: StrPath, follow_symlinks: bool = True) -> str:
    """Copy data from src to dst in the most efficient way possible.

    If follow_symlinks is not set and src is a symbolic link, a new
    symlink will be created instead of copying the file it points to.

    """
    a = os.fspath(src)
    b = os.fspath(dst)
    if _samefile(a, b):
        raise SameFileError(f"{a!r} and {b!r} are the same file")
    for fn in (a, b):
        try:
            mode = os.stat(fn).st_mode
        except OSError:
            # File most likely does not exist
            continue
        # XXX What about other special files? (sockets, devices...)
        if stat.S_ISFIFO(mode):
            raise SpecialFileError(f"`{fn}` is a named pipe")
    if not follow_symlinks and os.path.islink(a):
        os.symlink(os.readlink(a), b)
        return b
    with open(a, "rb", buffering=0) as fsrc:
        try:
            with open(b, "wb", buffering=0) as fdst:
                n = 1
                while n != 0:
                    n = lib.sys_copy(fsrc.fileno(), fdst.fileno())
                    if n == EINTR:
                        check_signals()
                    elif n < 0:
                        raise two_path_error(n, a, b)
        # Issue 43219, raise a less confusing exception
        except IsADirectoryError as e:
            if not os.path.exists(b):
                raise FileNotFoundError(f"Directory does not exist: {b}") from e
            raise
    return b


def copymode(src: StrPath, dst: StrPath, follow_symlinks: bool = True) -> None:
    """Copy mode bits from src to dst.

    If follow_symlinks is not set, symlinks aren't followed if and only
    if both `src` and `dst` are symlinks.  If `lchmod` isn't available
    (e.g. Linux) this method does nothing.

    """
    if not follow_symlinks and os.path.islink(src) and os.path.islink(dst):
        return
    os.chmod(dst, stat.S_IMODE(os.stat(src).st_mode))


def copystat(src: StrPath, dst: StrPath, follow_symlinks: bool = True) -> None:
    """Copy file metadata

    Copy the permission bits, last access time and last modification time
    from `src` to `dst`. The file contents, owner, and group are
    unaffected. `src` and `dst` are path-like objects or path names given as
    strings.

    If the optional flag `follow_symlinks` is not set, symlinks aren't
    followed if and only if both `src` and `dst` are symlinks.
    """
    if not follow_symlinks and os.path.islink(src) and os.path.islink(dst):
        return
    st = os.stat(src)
    os.utime(dst, ns=(st.st_atime_ns, st.st_mtime_ns))
    os.chmod(dst, stat.S_IMODE(st.st_mode))


def _inside(src: str, dst: str) -> str:
    return os.path.join(dst, os.path.basename(src)) if os.path.isdir(dst) else dst


def copy(src: StrPath, dst: StrPath, follow_symlinks: bool = True) -> str:
    """Copy data and mode bits ("cp src dst"). Return the file's destination.

    The destination may be a directory.

    If follow_symlinks is false, symlinks won't be followed. This
    resembles GNU's "cp -P src dst".

    If source and destination are the same file, a SameFileError will be
    raised.

    """
    a = os.fspath(src)
    b = _inside(a, os.fspath(dst))
    copyfile(a, b, follow_symlinks)
    copymode(a, b, follow_symlinks)
    return b


def copy2(src: StrPath, dst: StrPath, follow_symlinks: bool = True) -> str:
    """Copy data and metadata. Return the file's destination.

    Metadata is copied with copystat(). Please see the copystat function
    for more information.

    The destination may be a directory.

    If follow_symlinks is false, symlinks won't be followed. This
    resembles GNU's "cp -P src dst".
    """
    a = os.fspath(src)
    b = _inside(a, os.fspath(dst))
    copyfile(a, b, follow_symlinks)
    copystat(a, b, follow_symlinks)
    return b


def _copy2(src: str, dst: str) -> str:
    return copy2(src, dst)


def ignore_patterns(*patterns: str) -> Callable[[str, list[str]], set[str]]:
    """Function that can be used as copytree() ignore parameter.

    Patterns is a sequence of glob-style patterns
    that are used to exclude files"""
    kept = list(patterns)

    def _ignore_patterns(path: str, names: list[str]) -> set[str]:
        ignored_names: set[str] = set()
        for pattern in kept:
            for name in fnmatch.filter(names, pattern):
                ignored_names.add(name)
        return ignored_names
    return _ignore_patterns


def copytree(src: StrPath, dst: StrPath, symlinks: bool = False, ignore: Callable[[str, list[str]], set[str]] | None = None,
             copy_function: Callable[[str, str], str] | None = None, ignore_dangling_symlinks: bool = False,
             dirs_exist_ok: bool = False) -> str:
    """Recursively copy a directory tree and return the destination directory.

    If exception(s) occur, an Error is raised with a list of reasons.

    If the optional symlinks flag is true, symbolic links in the
    source tree result in symbolic links in the destination tree; if
    it is false, the contents of the files pointed to by symbolic
    links are copied. If the file pointed to by the symlink doesn't
    exist, an exception will be added in the list of errors raised in
    an Error exception at the end of the copy process.

    You can set the optional ignore_dangling_symlinks flag to true if you
    want to silence this exception. Notice that this has no effect on
    platforms that don't support os.symlink.

    The optional ignore argument is a callable. If given, it
    is called with the `src` parameter, which is the directory
    being visited by copytree(), and `names` which is the list of
    `src` contents, as returned by os.listdir():

        callable(src, names) -> ignored_names

    Since copytree() is called recursively, the callable will be
    called once for each directory that is copied. It returns a
    list of names relative to the `src` directory that should
    not be copied.

    The optional copy_function argument is a callable that will be used
    to copy each file. It will be called with the source path and the
    destination path as arguments. By default, copy2() is used, but any
    function that supports the same signature (like copy()) can be used.

    If dirs_exist_ok is false (the default) and `dst` already exists, a
    `FileExistsError` is raised. If `dirs_exist_ok` is true, the copying
    operation will continue if it encounters existing directories, and files
    within the `dst` tree will be overwritten by corresponding files from the
    `src` tree.
    """
    errors: list[tuple[str, str, str]] = []
    result = _copytree(errors, os.fspath(src), os.fspath(dst), symlinks, ignore,
                       _copy2 if copy_function is None else copy_function, ignore_dangling_symlinks, dirs_exist_ok)
    if errors:
        raise Error(str(errors))
    return result


def _copytree(errors: list[tuple[str, str, str]], src: str, dst: str, symlinks: bool,
              ignore: Callable[[str, list[str]], set[str]] | None, copy_function: Callable[[str, str], str],
              ignore_dangling_symlinks: bool, dirs_exist_ok: bool) -> str:
    entries = list(os.scandir(src))
    ignored_names: set[str] = set()
    if ignore is not None:
        ignored_names = ignore(src, [x.name for x in entries])
    os.makedirs(dst, exist_ok=dirs_exist_ok)
    for srcentry in entries:
        if srcentry.name in ignored_names:
            continue
        srcname = os.path.join(src, srcentry.name)
        dstname = os.path.join(dst, srcentry.name)
        try:
            if srcentry.is_symlink() and symlinks:
                # We can't just leave it to `copy_function` because legacy
                # code with a custom `copy_function` may rely on copytree
                # doing the right thing.
                os.symlink(os.readlink(srcname), dstname)
                copystat(srcname, dstname, False)
                continue
            # ignore dangling symlink if the flag is on
            if srcentry.is_symlink() and ignore_dangling_symlinks and not os.path.exists(os.readlink(srcname)):
                continue
            if srcentry.is_dir():
                _copytree(errors, srcname, dstname, symlinks, ignore, copy_function, ignore_dangling_symlinks, dirs_exist_ok)
            else:
                # Will raise a SpecialFileError for unsupported file types
                copy_function(srcname, dstname)
        except OSError as why:
            errors.append((srcname, dstname, str(why)))
    try:
        copystat(src, dst)
    except OSError as why:
        # Copying file access times may fail on Windows
        if sys.platform != "win32":
            errors.append((src, dst, str(why)))
    return dst


def _unlink(path: str) -> None:
    os.unlink(path)


def _rmdir(path: str) -> None:
    os.rmdir(path)


def _list(path: str) -> None:
    os.listdir(path)


def rmtree(path: StrPath, ignore_errors: bool = False, *,
           onexc: Callable[[Callable[[str], None], str, BaseException], None] | None = None) -> None:
    """Recursively delete a directory tree.

    If ignore_errors is set, errors are ignored; otherwise, if onexc
    is set, it is called to handle the error with arguments (func,
    path, exc) where func is platform and implementation dependent;
    path is the argument to that function that caused it to fail; and
    exc is the exception instance.  If ignore_errors is false and
    onexc is None, the exception is reraised.
    """
    n = lib.sys_rmtree(encode_path(os.fspath(path)), 1 if ignore_errors or onexc is not None else 0)
    if n < 0:
        raise os_error(n)
    if n == 0 or ignore_errors:
        return
    for note in taken(n).split(b"\0"):
        if not note:
            continue
        what = chr(note[0])
        space = note.find(b" ")
        failed = decode_name(note[space + 1:])
        e = path_error(int(note[1:space].decode("ascii")), failed)
        if what == "i":
            e = OSError("Cannot call rmtree on a symbolic link")
        if onexc is None:
            if what == "u" and sys.platform != "win32":
                # (as CPython's walk by descriptors names it: the directory)
                raise path_error(int(note[1:space].decode("ascii")), os.path.dirname(failed))
            raise e
        if what == "u" and sys.platform != "win32":
            # (likewise: by its name in the directory)
            e = path_error(int(note[1:space].decode("ascii")), os.path.basename(failed))
        if what == "r":
            # (what onexc did about something in it may have been enough)
            try:
                os.rmdir(failed)
                continue
            except FileNotFoundError:
                continue
            except OSError as again:
                e = again
        onexc(_unlink if what == "u" else _rmdir if what == "r" else _list, failed, e)


def move(src: StrPath, dst: StrPath, copy_function: Callable[[str, str], str] | None = None) -> str:
    """Recursively move a file or directory to another location. This is
    similar to the Unix "mv" command. Return the file or directory's
    destination.

    If dst is an existing directory or a symlink to a directory, then src is
    moved inside that directory. The destination path in that directory must
    not already exist.

    If dst already exists but is not a directory, it may be overwritten
    depending on os.rename() semantics.

    os.rename() is preferably used if the source and destination are on the
    same filesystem. In case os.rename() fails due to OSError (e.g. the user
    has write permission to *dst* file but not to its parent directory),
    this method falls back to using *copy_function* silently.
    Symlinks are also recreated under the new name if os.rename() fails
    because of cross filesystem renames.

    It's recommended to use os.rename() if atomic move is strictly required.

    The optional `copy_function` argument is a callable that will be used
    to copy the source or it will be delegated to `copytree`.
    By default, copy2() is used, but any function that supports the same
    signature (like copy()) can be used.

    A lot more could be done here...  A look at a mv.c shows a lot of
    the issues this implementation glosses over.

    """
    a = os.fspath(src)
    b = os.fspath(dst)
    real_dst = b
    if os.path.isdir(b):
        if _samefile(a, b) and not os.path.islink(a):
            # We might be on a case insensitive filesystem,
            # perform the rename anyway.
            os.rename(a, b)
            return b
        # The last part of a, a separator at its end or not
        altsep = os.path.altsep
        seps = os.path.sep if altsep is None else os.path.sep + altsep
        real_dst = os.path.join(b, os.path.basename(a.rstrip(seps)))
        if os.path.exists(real_dst):
            raise Error(f"Destination path '{real_dst}' already exists")
    try:
        os.rename(a, real_dst)
    except OSError:
        if os.path.islink(a):
            os.symlink(os.readlink(a), real_dst)
            os.unlink(a)
        elif os.path.isdir(a):
            if _destinsrc(a, b):
                raise Error(f"Cannot move a directory '{a}' into itself '{b}'.")
            copytree(a, real_dst, copy_function=copy_function, symlinks=True)
            rmtree(a)
        else:
            if copy_function is None:
                copy2(a, real_dst)
            else:
                copy_function(a, real_dst)
            os.unlink(a)
    return real_dst


def _destinsrc(src: str, dst: str) -> bool:
    a = os.path.realpath(src)
    b = os.path.realpath(dst)
    if not a.endswith(os.path.sep):
        a += os.path.sep
    if not b.endswith(os.path.sep):
        b += os.path.sep
    return b.startswith(a)


class usage:
    """What disk_usage() gives."""

    def __init__(self, total: int, used: int, free: int) -> None:
        self.total = total
        self.used = used
        self.free = free

    def __repr__(self) -> str:
        return f"usage(total={self.total}, used={self.used}, free={self.free})"


def disk_usage(path: StrPath) -> usage:
    """Return disk usage statistics about the given path.

    Returned value is an object with attributes 'total', 'used' and
    'free', which are the amount of total, used and free space, in bytes.
    """
    p = os.fspath(path)
    encoded = encode_path(p)
    total = lib.sys_disk(encoded, 0)
    if total < 0:
        raise path_error(total, p)
    return usage(total, lib.sys_disk(encoded, 1), lib.sys_disk(encoded, 2))


def _size_of(name: str) -> int:
    try:
        return int(os.environ[name])
    except (KeyError, ValueError):
        return 0


def get_terminal_size(fallback: tuple[int, int] = (80, 24)) -> os.terminal_size:
    """Get the size of the terminal window.

    For each of the two dimensions, the environment variable, COLUMNS
    and LINES respectively, is checked. If the variable is defined and
    the value is a positive integer, it is used.

    When COLUMNS or LINES is not defined, which is the common case,
    the terminal connected to sys.__stdout__ is queried
    by invoking os.get_terminal_size.

    If the terminal size cannot be successfully queried, either because
    the system doesn't support querying, or because we are not
    connected to a terminal, the value given in fallback parameter
    is used. Fallback defaults to (80, 24) which is the default
    size used by many terminal emulators.

    The value returned is a named tuple of type os.terminal_size.
    """
    # columns, lines are the working values
    columns = _size_of("COLUMNS")
    lines = _size_of("LINES")
    # only query if necessary
    if columns <= 0 or lines <= 0:
        found_columns = 0
        found_lines = 0
        try:
            size = os.get_terminal_size(1)
            found_columns = size.columns
            found_lines = size.lines
        except OSError:
            # stdout is closed, detached, or not a terminal
            pass
        if columns <= 0:
            columns = found_columns if found_columns else fallback[0]
        if lines <= 0:
            lines = found_lines if found_lines else fallback[1]
    return os.terminal_size((columns, lines))


# Check that a given file can be accessed with the correct mode.
# Additionally check that `file` is not a directory, as on Windows
# directories pass the os.access check.
def _access_check(fn: str, mode: int) -> bool:
    return os.path.exists(fn) and os.access(fn, mode) and not os.path.isdir(fn)


def which(cmd: StrPath, mode: int = 1, path: StrPath | None = None) -> str | None:
    """Given a command, mode, and a PATH string, return the path which
    conforms to the given mode on the PATH, or None if there is no such
    file.

    `mode` defaults to os.F_OK | os.X_OK. `path` defaults to the result
    of os.environ.get("PATH"), or can be overridden with a custom search
    path.

    """
    # If we're given a path with a directory part, look it up directly rather
    # than referring to PATH directories. This includes checking relative to
    # the current directory, e.g. ./script
    dirname, name = os.path.split(os.fspath(cmd))
    places: list[str] = []
    if dirname:
        places.append(dirname)
    else:
        # bpo-35755: Don't use os.defpath if the PATH environment variable
        # is set to an empty string
        where = os.fspath(path) if path is not None else os.environ["PATH"] if "PATH" in os.environ else os.defpath
        # PATH='' doesn't match, whereas PATH=':' looks in the current
        # directory
        if not where:
            return None
        places = where.split(os.pathsep)
        if sys.platform == "win32":
            places.insert(0, os.curdir)
    files = [name]
    if sys.platform == "win32":
        # PATHEXT is necessary to check on Windows.
        source = os.environ["PATHEXT"] if "PATHEXT" in os.environ else ""
        if not source:
            source = ".COM;.EXE;.BAT;.CMD;.VBS;.JS;.WS;.MSC"
        pathext = [ext.rstrip(".") for ext in source.split(os.pathsep) if ext]
        files = [name + ext for ext in pathext]
        # If X_OK in mode, simulate the cmd.exe behavior: look at direct
        # match if and only if the extension is in PATHEXT.
        # If X_OK not in mode, simulate the first result of where.exe:
        # always look at direct match before a PATHEXT match.
        normcmd = name.upper()
        if not (mode & os.X_OK) or any([normcmd.endswith(ext.upper()) for ext in pathext]):
            files.insert(0, name)
    seen: set[str] = set()
    for place in places:
        normdir = os.path.normcase(place)
        if normdir not in seen:
            seen.add(normdir)
            for thefile in files:
                found = os.path.join(place, thefile)
                if _access_check(found, mode):
                    return found
    return None
