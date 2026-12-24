# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""What the modules of files share (io, os, shutil...): paths as the system takes them, and the
OSError of an error of the system's. Not a module of CPython's.

PathLike's docstring and the messages are CPython 3.14's Lib/os.py. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: a Protocol of strs alone.
"""

from typing import Final, Protocol, TypeAlias

from snakehead_system import ffi, lib
from snakehead.pragma import cpp

__all__ = ["EINTR", "PathLike", "StrPath", "check_signals", "decode_name", "encode_path", "fspath", "os_error", "path_error",
           "taken", "two_path_error"]

# -EINTR, the same on every system: a signal interrupted the call
EINTR: Final = -4


class PathLike(Protocol):
    """Abstract base class for implementing the file system path protocol."""

    def __fspath__(self) -> str:
        """Return the file system path representation of the object."""
        ...


StrPath: TypeAlias = str | PathLike


def fspath(path: StrPath) -> str:
    """Return the path representation of a path-like object.

    If str or bytes is passed in, it is returned unchanged. Otherwise the
    os.PathLike interface is used to get the path representation. If the
    path representation is not str or bytes, TypeError is raised. If the
    provided path is not str, bytes, or os.PathLike, TypeError is raised.
    """
    if isinstance(path, str):
        return path
    return path.__fspath__()


@cpp("snakehead::check_signals", allocates="takes a safe point")
def check_signals() -> None:
    """After a call that a signal interrupted: KeyboardInterrupt if it was a Ctrl+C."""
    ...


def taken(n: int) -> bytes:
    """The n bytes the last call of the system left."""
    return ffi.buffer(lib.sys_data(), n)[:]


def _text(code: int) -> str:
    return taken(lib.sys_strerror(code)).decode("utf-8", "replace")


def os_error(code: int) -> OSError:
    """The OSError of a call's negative result: -errno, or -65536 - a Win32 error."""
    if code <= -65536:
        return OSError(0, _text(code), None, -code - 65536)
    return OSError(-code, _text(code))


def path_error(code: int, path: str) -> OSError:
    if code <= -65536:
        return OSError(0, _text(code), path, -code - 65536)
    return OSError(-code, _text(code), path)


def two_path_error(code: int, path: str, path2: str) -> OSError:
    if code <= -65536:
        return OSError(0, _text(code), path, -code - 65536, path2)
    return OSError(-code, _text(code), path, None, path2)


def encode_path(path: str) -> bytes:
    """A path as the system's functions take it: the bytes of its name, on Windows the UTF-8 of its
    UTF-16."""
    if "\0" in path:
        raise ValueError("embedded null character" if lib.sys_is_windows() else "embedded null byte")
    if lib.sys_is_windows():
        return path.encode("utf-8", "surrogatepass")
    return path.encode("utf-8", "surrogateescape")


def decode_name(name: bytes) -> str:
    """A name the system gave: encode_path's other way."""
    if lib.sys_is_windows():
        return name.decode("utf-8", "surrogatepass")
    return name.decode("utf-8", "surrogateescape")
