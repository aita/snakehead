# SPDX-License-Identifier: MIT AND PSF-2.0
"""stat: the bits of st_mode, and what they say.

The constants, the functions and their docstrings are CPython 3.14's Lib/stat.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; filemode() with its table written out; the flags of chflags() and of
Windows' file attributes left out.
"""

from typing import Final

ST_MODE: Final = 0
ST_INO: Final = 1
ST_DEV: Final = 2
ST_NLINK: Final = 3
ST_UID: Final = 4
ST_GID: Final = 5
ST_SIZE: Final = 6
ST_ATIME: Final = 7
ST_MTIME: Final = 8
ST_CTIME: Final = 9

S_IFDIR: Final = 0o040000   # directory
S_IFCHR: Final = 0o020000   # character device
S_IFBLK: Final = 0o060000   # block device
S_IFREG: Final = 0o100000   # regular file
S_IFIFO: Final = 0o010000   # fifo (named pipe)
S_IFLNK: Final = 0o120000   # symbolic link
S_IFSOCK: Final = 0o140000  # socket file

S_ISUID: Final = 0o4000  # set UID bit
S_ISGID: Final = 0o2000  # set GID bit
S_ISVTX: Final = 0o1000  # sticky bit
S_IREAD: Final = 0o0400
S_IWRITE: Final = 0o0200
S_IEXEC: Final = 0o0100
S_IRWXU: Final = 0o0700
S_IRUSR: Final = 0o0400
S_IWUSR: Final = 0o0200
S_IXUSR: Final = 0o0100
S_IRWXG: Final = 0o0070
S_IRGRP: Final = 0o0040
S_IWGRP: Final = 0o0020
S_IXGRP: Final = 0o0010
S_IRWXO: Final = 0o0007
S_IROTH: Final = 0o0004
S_IWOTH: Final = 0o0002
S_IXOTH: Final = 0o0001


def S_IMODE(mode: int, /) -> int:
    """Return the portion of the file's mode that can be set by
    os.chmod().
    """
    return mode & 0o7777


def S_IFMT(mode: int, /) -> int:
    """Return the portion of the file's mode that describes the
    file type.
    """
    return mode & 0o170000


def S_ISDIR(mode: int, /) -> bool:
    """Return True if mode is from a directory."""
    return S_IFMT(mode) == S_IFDIR


def S_ISCHR(mode: int, /) -> bool:
    """Return True if mode is from a character special device file."""
    return S_IFMT(mode) == S_IFCHR


def S_ISBLK(mode: int, /) -> bool:
    """Return True if mode is from a block special device file."""
    return S_IFMT(mode) == S_IFBLK


def S_ISREG(mode: int, /) -> bool:
    """Return True if mode is from a regular file."""
    return S_IFMT(mode) == S_IFREG


def S_ISFIFO(mode: int, /) -> bool:
    """Return True if mode is from a FIFO (named pipe)."""
    return S_IFMT(mode) == S_IFIFO


def S_ISLNK(mode: int, /) -> bool:
    """Return True if mode is from a symbolic link."""
    return S_IFMT(mode) == S_IFLNK


def S_ISSOCK(mode: int, /) -> bool:
    """Return True if mode is from a socket."""
    return S_IFMT(mode) == S_IFSOCK


def filemode(mode: int, /) -> str:
    """Convert a file's mode to a string of the form '-rwxrwxrwx'."""
    kinds = {S_IFLNK: "l", S_IFSOCK: "s", S_IFREG: "-", S_IFBLK: "b", S_IFDIR: "d", S_IFCHR: "c", S_IFIFO: "p"}
    out = kinds.get(S_IFMT(mode), "?")
    for shift, special, letter in [(6, S_ISUID, "s"), (3, S_ISGID, "s"), (0, S_ISVTX, "t")]:
        bits = mode >> shift
        out += "r" if bits & 4 else "-"
        out += "w" if bits & 2 else "-"
        if mode & special:
            out += letter if bits & 1 else letter.upper()
        else:
            out += "x" if bits & 1 else "-"
    return out
