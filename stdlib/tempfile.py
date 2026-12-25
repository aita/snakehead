# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="attr-defined"
"""Temporary files.

This module provides generic, low- and high-level interfaces for
creating temporary files and directories.  All of the interfaces
provided by this module can be used without fear of race conditions
except for 'mktemp'.  'mktemp' is subject to race conditions and
should not be used; it is provided for backward compatibility only.

This is CPython 3.14's Lib/tempfile.py. Copyright (c) 2002-2025 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; names are strs; NamedTemporaryFile() gives a file that removes itself, not a
wrapper around one; what the program let go of without closing it is removed by the C record of an
open file (snakehead_system), at a collection or the program's end; no SpooledTemporaryFile.
"""

import os
from collections.abc import Callable
from types import TracebackType
from typing import Final, Literal, TypeAlias, overload

from io import BufferedRandom, FileIO, TextIOWrapper, UnsupportedOperation
from shutil import rmtree as _remove_tree
from snakehead_files import StrPath, encode_path
from snakehead_system import ffi, lib

__all__ = ["NamedBinaryFile", "NamedTemporaryFile", "NamedTextFile", "TMP_MAX", "TemporaryDirectory", "TemporaryFile",
           "gettempdir", "gettempprefix", "mkdtemp", "mkstemp", "mktemp", "tempdir"]

# This is more than enough.
# Each name contains over 40 random bits.  Even with a million temporary
# files, the chance of a conflict is less than 1 in a million, and with
# 20 attempts, it is less than 1e-120.
TMP_MAX: Final = 20

# the system's O_BINARY on Windows, 0 elsewhere
_BINARY = lib.sys_open_flag(11)

_TextMode: TypeAlias = Literal["r", "w", "a", "x", "r+", "w+", "a+", "x+", "rt", "wt", "at", "xt", "r+t", "w+t", "a+t", "x+t"]
_BinaryMode: TypeAlias = Literal["rb", "wb", "ab", "xb", "r+b", "rb+", "w+b", "wb+", "a+b", "ab+", "x+b", "xb+"]

tempdir: str | None = None


def _random_name() -> str:
    characters = "abcdefghijklmnopqrstuvwxyz0123456789_"
    return "".join([characters[b % 37] for b in os.urandom(8)])


def _candidate_tempdir_list() -> list[str]:
    """Generate a list of candidate temporary directories which
    _get_default_tempdir will try."""
    dirlist: list[str] = []
    # First, try the environment.
    for envname in ("TMPDIR", "TEMP", "TMP"):
        dirname = os.getenv(envname)
        if dirname is not None and dirname:
            dirlist.append(dirname)
    # Failing that, try OS-specific locations.
    if os.name == "nt":
        dirlist.extend([os.path.expanduser(r"~\AppData\Local\Temp"), os.path.expandvars(r"%SYSTEMROOT%\Temp"),
                        r"c:\temp", r"c:\tmp", r"\temp", r"\tmp"])
    else:
        dirlist.extend(["/tmp", "/var/tmp", "/usr/tmp"])
    # As a last resort, the current directory.
    try:
        dirlist.append(os.getcwd())
    except OSError:
        dirlist.append(os.curdir)
    return dirlist


def _usable(directory: str) -> bool:
    """Whether a file can be made and written in the directory."""
    for _ in range(TMP_MAX):
        filename = os.path.join(directory, _random_name())
        try:
            fd = os.open(filename, os.O_RDWR | os.O_CREAT | os.O_EXCL | _BINARY, 0o600)
        except FileExistsError:
            continue
        except OSError:
            return False   # no point trying more names in this directory
        written = True
        try:
            os.write(fd, b"blat")
        except OSError:
            written = False
        os.close(fd)
        os.unlink(filename)
        return written
    return False


def gettempdir() -> str:
    """Returns tempfile.tempdir as str."""
    global tempdir
    known = tempdir
    if known is not None:
        return known
    dirlist = _candidate_tempdir_list()
    for name in dirlist:
        directory = name if name == os.curdir else os.path.abspath(name)
        if _usable(directory):
            tempdir = directory
            return directory
    raise FileNotFoundError(2, f"No usable temporary directory found in {dirlist}")


def gettempprefix() -> str:
    """The default prefix for temporary directories as string."""
    return "tmp"


def _place(dir: StrPath | None) -> str:
    return gettempdir() if dir is None else os.fspath(dir)


def mkstemp(suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None, text: bool = False) -> tuple[int, str]:
    """User-callable function to create and return a unique temporary
    file.  The return value is a pair (fd, name) where fd is the
    file descriptor returned by os.open, and name is the filename.

    If 'suffix' is not None, the file name will end with that suffix,
    otherwise there will be no suffix.

    If 'prefix' is not None, the file name will begin with that prefix,
    otherwise a default prefix is used.

    If 'dir' is not None, the file will be created in that directory,
    otherwise a default directory is used.

    If 'text' is specified and true, the file is opened in text
    mode.  Else (the default) the file is opened in binary mode.

    If any of 'suffix', 'prefix' and 'dir' are not None, they must be the
    same type.  If they are bytes, the returned name will be bytes; str
    otherwise.

    The file is readable and writable only by the creating user ID.
    If the operating system uses permission bits to indicate whether a
    file is executable, the file is executable by no one. The file
    descriptor is not inherited by children of this process.

    Caller is responsible for deleting the file when done with it.
    """
    pre = "tmp" if prefix is None else prefix
    suf = "" if suffix is None else suffix
    directory = os.path.abspath(_place(dir))
    flags = os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | (0 if text else _BINARY)
    for seq in range(TMP_MAX):
        file = os.path.join(directory, pre + _random_name() + suf)
        try:
            return os.open(file, flags, 0o600), file
        except FileExistsError:
            continue    # try again
        except PermissionError:
            # See the comment in mkdtemp().
            if os.name == "nt" and os.path.isdir(directory) and seq < TMP_MAX - 1:
                continue
            raise
    raise FileExistsError(17, "No usable temporary file name found")


def mkdtemp(suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None) -> str:
    """User-callable function to create and return a unique temporary
    directory.  The return value is the pathname of the directory.

    Arguments are as for mkstemp, except that the 'text' argument is
    not accepted.

    The directory is readable, writable, and searchable only by the
    creating user.

    Caller is responsible for deleting the directory when done with it.
    """
    pre = "tmp" if prefix is None else prefix
    suf = "" if suffix is None else suffix
    directory = _place(dir)
    for seq in range(TMP_MAX):
        file = os.path.join(directory, pre + _random_name() + suf)
        try:
            os.mkdir(file, 0o700)
        except FileExistsError:
            continue    # try again
        except PermissionError:
            # On Posix, this exception is raised when the user has no
            # write access to the parent directory.
            # On Windows, it is also raised when a directory with
            # the chosen name already exists, or if the parent directory
            # is not a directory.
            # We cannot distinguish between "directory-exists-error" and
            # "access-denied-error".
            if os.name == "nt" and os.path.isdir(directory) and seq < TMP_MAX - 1:
                continue
            raise
        return os.path.abspath(file)
    raise FileExistsError(17, "No usable temporary directory name found")


def mktemp(suffix: str = "", prefix: str = "tmp", dir: StrPath | None = None) -> str:
    """User-callable function to return a unique temporary file name.  The
    file is not created.

    Arguments are similar to mkstemp, except that the 'text' argument is
    not accepted, and suffix=None, prefix=None and bytes file names are not
    supported.

    THIS FUNCTION IS UNSAFE AND SHOULD NOT BE USED.  The file name may
    refer to a file that did not exist at some point, but by the time
    you get around to creating it, someone else may have beaten you to
    the punch.
    """
    directory = _place(dir)
    for _ in range(TMP_MAX):
        file = os.path.join(directory, prefix + _random_name() + suffix)
        if not os.path.lexists(file):
            return file
    raise FileExistsError(17, "No usable temporary filename found")


class _Doomed:
    """A record whose finalizer, or the program's end, removes the file (1) or the tree (2) at path."""

    def __init__(self, path: str, kind: int) -> None:
        self._record = ffi.gc(lib.file_new(-1, 0, 0), lib.file_free)
        lib.file_doom(self._record, encode_path(path), kind)

    def spare(self) -> None:
        none = b""
        lib.file_doom(self._record, none, 0)


def _removed(path: str) -> None:
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass


class NamedBinaryFile(BufferedRandom):
    """What NamedTemporaryFile() gives for bytes: a file that is removed when it is closed."""

    def __init__(self, raw: FileIO, path: str, buffering: int, reads: bool, delete: bool, delete_on_close: bool) -> None:
        super().__init__(raw, buffering if buffering > 1 else 131072)
        self._doomed = _Doomed(path, 1 if delete else 0)
        self._path = path
        self._reads = reads
        if not reads:
            raw.write_only()
        self._delete = delete
        self._delete_on_close = delete_on_close

    @property
    def name(self) -> str:
        return self._path

    @property
    def file(self) -> "NamedBinaryFile":
        return self

    def read(self, size: int | None = -1, /) -> bytes:
        """Read and return up to n bytes."""
        if not self._reads:
            raise UnsupportedOperation("read")
        return super().read(size)

    def readline(self, size: int | None = -1, /) -> bytes:
        if not self._reads:
            raise UnsupportedOperation("read")
        return super().readline(size)

    def close(self) -> None:
        """
        Close the temporary file, possibly deleting it.
        """
        try:
            super().close()
        finally:
            if self._delete and self._delete_on_close:
                self.cleanup()

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        try:
            self.close()
        finally:
            if self._delete:
                self.cleanup()

    def cleanup(self) -> None:
        self._delete = False
        self._doomed.spare()
        _removed(self._path)


class NamedTextFile(TextIOWrapper):
    """What NamedTemporaryFile() gives for text."""

    def __init__(self, raw: FileIO, path: str, mode: str, buffering: int, encoding: str | None, errors: str | None,
                 newline: str | None, delete: bool, delete_on_close: bool) -> None:
        super().__init__(BufferedRandom(raw, buffering if buffering > 1 else 131072), encoding, errors, newline, buffering == 1)
        if "+" not in mode and "r" not in mode:
            raw.write_only()
        self._doomed = _Doomed(path, 1 if delete else 0)
        self._path = path
        self._delete = delete
        self._delete_on_close = delete_on_close

    @property
    def name(self) -> str:
        return self._path

    @property
    def file(self) -> "NamedTextFile":
        return self

    def close(self) -> None:
        """
        Close the temporary file, possibly deleting it.
        """
        try:
            super().close()
        finally:
            if self._delete and self._delete_on_close:
                self.cleanup()

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        try:
            self.close()
        finally:
            if self._delete:
                self.cleanup()

    def cleanup(self) -> None:
        self._delete = False
        self._doomed.spare()
        _removed(self._path)


@overload
def NamedTemporaryFile(mode: _BinaryMode = "w+b", buffering: int = -1, encoding: None = None, newline: None = None,
                       suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None, delete: bool = True,
                       *, errors: None = None, delete_on_close: bool = True) -> NamedBinaryFile: ...
@overload
def NamedTemporaryFile(mode: _TextMode, buffering: int = -1, encoding: str | None = None, newline: str | None = None,
                       suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None, delete: bool = True,
                       *, errors: str | None = None, delete_on_close: bool = True) -> NamedTextFile: ...
def NamedTemporaryFile(mode: str = "w+b", buffering: int = -1, encoding: str | None = None, newline: str | None = None,
                       suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None, delete: bool = True,
                       *, errors: str | None = None, delete_on_close: bool = True) -> NamedBinaryFile | NamedTextFile:
    """Create and return a temporary file.
    Arguments:
    'prefix', 'suffix', 'dir' -- as for mkstemp.
    'mode' -- the mode argument to io.open (default "w+b").
    'buffering' -- the buffer size argument to io.open (default -1).
    'encoding' -- the encoding argument to io.open (default None)
    'newline' -- the newline argument to io.open (default None)
    'delete' -- whether the file is automatically deleted (default True).
    'delete_on_close' -- if 'delete', whether the file is deleted on close
       (default True) or otherwise either on context manager exit
       (if context manager was used) or on object finalization. .
    'errors' -- the errors argument to io.open (default None)
    The file is created as mkstemp() would do it.

    Returns an object with a file-like interface; the name of the file
    is accessible as its 'name' attribute.  The file will be automatically
    deleted when it is closed unless the 'delete' argument is set to False.

    On POSIX, NamedTemporaryFiles cannot be automatically deleted if
    the creating process is terminated abruptly with a SIGKILL signal.
    Windows can delete the file even in this case.
    """
    fd, path = mkstemp(suffix, prefix, dir)
    raw = FileIO(fd, "rb+")
    try:
        if "b" in mode:
            return NamedBinaryFile(raw, path, buffering, "+" in mode or "r" in mode, delete, delete_on_close)
        return NamedTextFile(raw, path, mode, buffering, encoding, errors, newline, delete, delete_on_close)
    except (LookupError, ValueError):
        raw.close()
        # (its record may have removed it already)
        _removed(path)
        raise


@overload
def TemporaryFile(mode: _BinaryMode = "w+b", buffering: int = -1, encoding: None = None, newline: None = None,
                  suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None,
                  *, errors: None = None) -> BufferedRandom: ...
@overload
def TemporaryFile(mode: _TextMode, buffering: int = -1, encoding: str | None = None, newline: str | None = None,
                  suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None,
                  *, errors: str | None = None) -> TextIOWrapper: ...
def TemporaryFile(mode: str = "w+b", buffering: int = -1, encoding: str | None = None, newline: str | None = None,
                  suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None,
                  *, errors: str | None = None) -> BufferedRandom | TextIOWrapper:
    """Create and return a temporary file.
        Arguments:
        'prefix', 'suffix', 'dir' -- as for mkstemp.
        'mode' -- the mode argument to io.open (default "w+b").
        'buffering' -- the buffer size argument to io.open (default -1).
        'encoding' -- the encoding argument to io.open (default None)
        'newline' -- the newline argument to io.open (default None)
        'errors' -- the errors argument to io.open (default None)
        The file is created as mkstemp() would do it.

        Returns an object with a file-like interface.  The file has no
        name, and will cease to exist when it is closed.
        """
    fd, path = mkstemp(suffix, prefix, dir)
    if os.name == "nt":
        # an open file cannot be removed there: it is when it is closed
        raw = FileIO(fd, "rb+")
        if "b" in mode:
            return NamedBinaryFile(raw, path, buffering, "+" in mode or "r" in mode, True, True)
        try:
            return NamedTextFile(raw, path, mode, buffering, encoding, errors, newline, True, True)
        except (LookupError, ValueError):
            raw.close()
            _removed(path)
            raise
    os.unlink(path)
    file = BufferedRandom(FileIO(fd, "rb+"), buffering if buffering > 1 else 131072)
    if "b" in mode:
        return file
    try:
        return TextIOWrapper(file, encoding, errors, newline, buffering == 1)
    except (LookupError, ValueError):
        file.close()
        raise


class TemporaryDirectory:
    """Create and return a temporary directory.  This has the same
    behavior as mkdtemp but can be used as a context manager.  For
    example:

        with TemporaryDirectory() as tmpdir:
            ...

    Upon exiting the context, the directory and everything contained
    in it are removed (unless delete=False is passed or an exception
    is raised during cleanup and ignore_cleanup_errors is not True).

    Optional Arguments:
        suffix - A str suffix for the directory name.  (see mkdtemp)
        prefix - A str prefix for the directory name.  (see mkdtemp)
        dir - A directory to create this temp dir in.  (see mkdtemp)
        ignore_cleanup_errors - False; ignore exceptions during cleanup?
        delete - True; whether the directory is automatically deleted.
    """

    def __init__(self, suffix: str | None = None, prefix: str | None = None, dir: StrPath | None = None,
                 ignore_cleanup_errors: bool = False, *, delete: bool = True) -> None:
        self.name = mkdtemp(suffix, prefix, dir)
        self._ignore_cleanup_errors = ignore_cleanup_errors
        self._delete = delete
        self._doomed = _Doomed(self.name, 2 if delete else 0)

    def __repr__(self) -> str:
        return f"<TemporaryDirectory {self.name!r}>"

    def __enter__(self) -> str:
        return self.name

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
        if self._delete:
            self.cleanup()

    def cleanup(self) -> None:
        self._doomed.spare()
        if os.path.lexists(self.name):
            _clear(self.name, self._ignore_cleanup_errors, False)


def _clear(name: str, ignore_errors: bool, repeated: bool) -> None:
    """rmtree, which makes what it may not remove writable and tries again."""
    def onexc(func: Callable[[str], None], path: str, exc: BaseException) -> None:
        if isinstance(exc, FileNotFoundError):
            return
        if not isinstance(exc, PermissionError) or repeated:
            if ignore_errors:
                return
            raise exc
        try:
            if path != name:
                _resetperms(os.path.dirname(path))
            _resetperms(path)
            if os.path.isdir(path) and not os.path.islink(path):
                _clear(path, ignore_errors, True)
            else:
                os.unlink(path)
        except FileNotFoundError:
            pass
        except OSError:
            if not ignore_errors:
                raise
    _remove_tree(name, onexc=onexc)


def _resetperms(path: str) -> None:
    if not os.path.islink(path):
        os.chmod(path, 0o700)
