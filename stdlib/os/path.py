# SPDX-License-Identifier: MIT AND PSF-2.0
"""os.path: posixpath, or on Windows ntpath.

CPython's os.path is one of the two modules. Which system it is is known when the program runs here,
so each function calls the system's own; those that are the same in both are posixpath's.

The docstrings are CPython 3.14's Lib/posixpath.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: none.
"""

import ntpath
import posixpath
import sys
from collections.abc import Iterable
from posixpath import commonprefix as commonprefix
from posixpath import exists as exists
from posixpath import getatime as getatime
from posixpath import getctime as getctime
from posixpath import getmtime as getmtime
from posixpath import getsize as getsize
from posixpath import isdir as isdir
from posixpath import isfile as isfile
from posixpath import islink as islink
from posixpath import lexists as lexists
from posixpath import samefile as samefile
from posixpath import sameopenfile as sameopenfile
from posixpath import samestat as samestat
from snakehead_files import StrPath
from snakehead_osbase import ALLOW_MISSING as ALLOW_MISSING
from snakehead_osbase import AllowMissing, on_windows
from snakehead_osbase import isjunction as isjunction

curdir = "."
pardir = ".."
extsep = "."
sep = "\\" if on_windows else "/"
pathsep = ";" if on_windows else ":"
defpath = ".;C:\\bin" if on_windows else "/bin:/usr/bin"
altsep: str | None = "/" if on_windows else None
devnull = "nul" if on_windows else "/dev/null"


def normcase(s: StrPath) -> str:
    """Normalize case of pathname.  Has no effect under Posix"""
    return ntpath.normcase(s) if on_windows else posixpath.normcase(s)


def isabs(s: StrPath) -> bool:
    """Test whether a path is absolute"""
    return ntpath.isabs(s) if on_windows else posixpath.isabs(s)


def join(a: StrPath, *p: StrPath) -> str:
    """Join two or more pathname components, inserting '/' as needed.
    If any component is an absolute path, all previous path components
    will be discarded.  An empty last part will result in a path that
    ends with a separator."""
    return ntpath.join(a, *p) if on_windows else posixpath.join(a, *p)


def split(p: StrPath) -> tuple[str, str]:
    """Split a pathname.  Returns tuple "(head, tail)" where "tail" is
    everything after the final slash.  Either part may be empty."""
    return ntpath.split(p) if on_windows else posixpath.split(p)


def splitext(p: StrPath) -> tuple[str, str]:
    """Split the extension from a pathname.

    Extension is everything from the last dot to the end, ignoring
    leading dots.  Returns "(root, ext)"; ext may be empty."""
    return ntpath.splitext(p) if on_windows else posixpath.splitext(p)


def splitdrive(p: StrPath) -> tuple[str, str]:
    """Split a pathname into drive and path. On Posix, drive is always
    empty."""
    return ntpath.splitdrive(p) if on_windows else posixpath.splitdrive(p)


def splitroot(p: StrPath) -> tuple[str, str, str]:
    """Split a pathname into drive, root and tail.

    The tail contains anything after the root."""
    return ntpath.splitroot(p) if on_windows else posixpath.splitroot(p)


def basename(p: StrPath) -> str:
    """Returns the final component of a pathname"""
    return ntpath.basename(p) if on_windows else posixpath.basename(p)


def dirname(p: StrPath) -> str:
    """Returns the directory component of a pathname"""
    return ntpath.dirname(p) if on_windows else posixpath.dirname(p)


def ismount(path: StrPath) -> bool:
    """Test whether a path is a mount point"""
    return ntpath.ismount(path) if on_windows else posixpath.ismount(path)


def expanduser(path: StrPath) -> str:
    """Expand ~ and ~user constructions.  If user or $HOME is unknown,
    do nothing."""
    return ntpath.expanduser(path) if on_windows else posixpath.expanduser(path)


def expandvars(path: StrPath) -> str:
    """Expand shell variables of form $var and ${var}.  Unknown variables
    are left unchanged."""
    return ntpath.expandvars(path) if on_windows else posixpath.expandvars(path)


def normpath(path: StrPath) -> str:
    """Normalize path, eliminating double slashes, etc."""
    return ntpath.normpath(path) if on_windows else posixpath.normpath(path)


def abspath(path: StrPath) -> str:
    """Return an absolute path."""
    return ntpath.abspath(path) if on_windows else posixpath.abspath(path)


def realpath(filename: StrPath, *, strict: bool | AllowMissing = False) -> str:
    """Return the canonical path of the specified filename, eliminating any
    symbolic links encountered in the path."""
    if sys.platform == "win32":
        return ntpath.realpath(filename, strict=strict if isinstance(strict, bool) else ntpath.ALLOW_MISSING)
    else:
        return posixpath.realpath(filename, strict=strict if isinstance(strict, bool) else posixpath.ALLOW_MISSING)


def relpath(path: StrPath, start: StrPath | None = None) -> str:
    """Return a relative version of a path"""
    return ntpath.relpath(path, start) if on_windows else posixpath.relpath(path, start)


def commonpath(paths: Iterable[str]) -> str:
    """Given a sequence of path names, returns the longest common sub-path."""
    return ntpath.commonpath(paths) if on_windows else posixpath.commonpath(paths)
