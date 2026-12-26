# SPDX-License-Identifier: MIT AND PSF-2.0
"""What os and os.path share: the environment, the current directory, stat() and links. Each is os's,
which gives it under its own name; a module of its own, as os.path needs them and os needs os.path.

The docstrings and the behaviour are CPython 3.14's Lib/os.py and Modules/posixmodule.c. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; str
names and values alone; a stat_result is an object and not a tuple; no dir_fd.
"""

from collections.abc import Iterator

from snakehead_files import (EINTR, StrPath, check_signals, decode_name, encode_path, fspath, os_error, path_error,
                             taken)
from snakehead_system import lib

__all__ = ["ALLOW_MISSING", "AllowMissing", "Environ", "environ", "getcwd", "isjunction", "lstat", "on_windows", "put", "readlink", "remove", "stat", "stat_result"]

on_windows: bool = lib.sys_is_windows() != 0


class AllowMissing:
    """Special value for use in realpath()."""

    def __repr__(self) -> str:
        return "os.path.ALLOW_MISSING"


ALLOW_MISSING = AllowMissing()


def getcwd() -> str:
    """Return a unicode string representing the current working directory."""
    n = lib.sys_getcwd()
    if n < 0:
        raise os_error(n)
    return decode_name(taken(n))


class stat_result:
    """stat_result: Result from stat, fstat, or lstat."""

    def __init__(self) -> None:
        self.st_mode = lib.sys_stat_field(0)
        self.st_ino = lib.sys_stat_field(1)
        self.st_dev = lib.sys_stat_field(2)
        self.st_nlink = lib.sys_stat_field(3)
        self.st_uid = lib.sys_stat_field(4)
        self.st_gid = lib.sys_stat_field(5)
        self.st_size = lib.sys_stat_field(6)
        self.st_atime_ns = lib.sys_stat_field(7)
        self.st_mtime_ns = lib.sys_stat_field(8)
        self.st_ctime_ns = lib.sys_stat_field(9)
        self.st_blksize = lib.sys_stat_field(10)
        self.st_blocks = lib.sys_stat_field(11)
        self.st_atime = _seconds(self.st_atime_ns)
        self.st_mtime = _seconds(self.st_mtime_ns)
        self.st_ctime = _seconds(self.st_ctime_ns)

    def _key(self) -> tuple[int, int, int, int, int, int, int, int, int, int]:
        """What CPython's tuple holds."""
        return (self.st_mode, self.st_ino, self.st_dev, self.st_nlink, self.st_uid, self.st_gid, self.st_size,
                self.st_atime_ns // 1000000000, self.st_mtime_ns // 1000000000, self.st_ctime_ns // 1000000000)

    def __eq__(self, other: object) -> bool:
        return isinstance(other, stat_result) and self._key() == other._key()

    def __hash__(self) -> int:
        return hash(self._key())

    def __repr__(self) -> str:
        return (f"os.stat_result(st_mode={self.st_mode}, st_ino={self.st_ino}, st_dev={self.st_dev}, st_nlink={self.st_nlink}, "
                f"st_uid={self.st_uid}, st_gid={self.st_gid}, st_size={self.st_size}, st_atime={self.st_atime_ns // 1000000000}, "
                f"st_mtime={self.st_mtime_ns // 1000000000}, st_ctime={self.st_ctime_ns // 1000000000})")


def _seconds(ns: int) -> float:
    return float(ns // 1000000000) + 1e-9 * float(ns % 1000000000)


def _stat(path: str, follow: int) -> stat_result:
    name = encode_path(path)
    r = lib.sys_stat(name, follow)
    while r == EINTR:
        check_signals()
        r = lib.sys_stat(name, follow)
    if r < 0:
        raise path_error(r, path)
    return stat_result()


def stat(path: StrPath | int, *, follow_symlinks: bool = True) -> stat_result:
    """Perform a stat system call on the given path.

      path
        Path to be examined; can be string, bytes, a path-like object or
        open-file-descriptor int.
      follow_symlinks
        If False, and the last element of the path is a symbolic link,
        stat will examine the symbolic link itself instead of the file
        the link points to.
    """
    if isinstance(path, int):
        r = lib.sys_fstat(path)
        if r < 0:
            raise os_error(r)
        return stat_result()
    return _stat(fspath(path), 1 if follow_symlinks else 0)


def isjunction(path: StrPath) -> bool:
    """Test whether a path is a junction"""
    return lib.sys_is_junction(encode_path(fspath(path))) > 0


def lstat(path: StrPath) -> stat_result:
    """Perform a stat system call on the given path, without following symbolic links.

    Like stat(), but do not follow symbolic links.
    Equivalent to stat(path, follow_symlinks=False).
    """
    return _stat(fspath(path), 0)


def readlink(path: StrPath) -> str:
    """Return a string representing the path to which the symbolic link points."""
    name = fspath(path)
    n = lib.sys_readlink(encode_path(name))
    if n < 0:
        raise path_error(n, name)
    return decode_name(taken(n))


class Environ:
    """os.environ: the environment as the program found it, and what it sets there since."""

    def __init__(self) -> None:
        self._data: dict[str, str] = {}
        i = 0
        n = lib.sys_environ(i)
        while n >= 0:
            entry = decode_name(taken(n))
            # (Windows has entries such as "=C:=C:\\dir", which CPython leaves out)
            at = entry.find("=")
            if at > 0:
                name = entry[:at]
                self._data[name.upper() if on_windows else name] = entry[at + 1 :]
            i += 1
            n = lib.sys_environ(i)

    def _key(self, key: str) -> str:
        return key.upper() if on_windows else key

    def __getitem__(self, key: str) -> str:
        value = self._data.get(self._key(key))
        if value is None:
            raise KeyError(key)
        return value

    def __setitem__(self, key: str, value: str) -> None:
        name = self._key(key)
        put(name, value)
        self._data[name] = value

    def __delitem__(self, key: str) -> None:
        name = self._key(key)
        remove(name)
        if name not in self._data:
            raise KeyError(key)
        del self._data[name]

    def __contains__(self, key: str) -> bool:
        return self._key(key) in self._data

    def __len__(self) -> int:
        return len(self._data)

    def __iter__(self) -> Iterator[str]:
        for key in list(self._data):
            yield key

    def __repr__(self) -> str:
        shown = ", ".join(f"{key!r}: {value!r}" for key, value in self._data.items())
        return f"environ({{{shown}}})"

    def get(self, key: str, default: str | None = None) -> str | None:
        """Return the value for key if key is in the dictionary, else default."""
        value = self._data.get(self._key(key))
        return default if value is None else value

    def keys(self) -> list[str]:
        return list(self._data)

    def values(self) -> list[str]:
        return list(self._data.values())

    def items(self) -> list[tuple[str, str]]:
        return list(self._data.items())

    def copy(self) -> dict[str, str]:
        return dict(self._data)

    def setdefault(self, key: str, value: str) -> str:
        if key not in self:
            self[key] = value
        return self[key]

    def pop(self, key: str, default: str | None = None) -> str | None:
        value = self._data.get(self._key(key))
        if value is None:
            if default is None:
                raise KeyError(key)
            return default
        del self[key]
        return value

    def update(self, other: dict[str, str]) -> None:
        for key, value in other.items():
            self[key] = value


def put(name: str, value: str) -> None:
    if not name or "=" in name:
        raise ValueError("illegal environment variable name")
    r = lib.sys_setenv(encode_path(name), encode_path(value), 0)
    if r < 0:
        raise os_error(r)


def remove(name: str) -> None:
    none = b""
    r = lib.sys_setenv(encode_path(name), none, 1)
    if r < 0:
        raise os_error(r)


environ = Environ()
