# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="attr-defined, no-any-return, overload-overlap"
"""Object-oriented filesystem paths.

This module provides classes to represent abstract paths and concrete
paths with operations that have semantics appropriate for different
operating systems.

This is CPython 3.14's Lib/pathlib/__init__.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; a Path is a Path on every system, which prints as the PosixPath or the
WindowsPath it is in CPython; its parts are read when it is made; a method that makes another path makes
it with type(self)(str); no bytes(p), owner(), group(), from_uri(), is_reserved() or info.
"""

import ntpath
import os
import posixpath
import shutil
import stat
from collections.abc import Callable, Iterator
from io import BufferedRandom, BufferedReader, BufferedWriter, FileIO, TextIOWrapper, open_as
from typing import Literal, Self, TypeAlias, overload

from snakehead_files import StrPath
from snakehead_glob import Globber
from snakehead_pattern import Pattern, match_parts

__all__ = ["Path", "PosixPath", "PurePath", "PurePosixPath", "PureWindowsPath", "UnsupportedOperation", "WindowsPath",
           "_snk_method_open"]

_Text: TypeAlias = Literal["r", "r+", "+r", "rt", "tr", "rt+", "r+t", "+rt", "tr+", "t+r", "+tr", "w", "w+", "+w", "wt", "tw", "wt+",
                           "w+t", "+wt", "tw+", "t+w", "+tw", "a", "a+", "+a", "at", "ta", "at+", "a+t", "+at", "ta+", "t+a", "+ta",
                           "x", "x+", "+x", "xt", "tx", "xt+", "x+t", "+xt", "tx+", "t+x", "+tx"]
_Reading: TypeAlias = Literal["rb", "br"]
_Writing: TypeAlias = Literal["wb", "bw", "ab", "ba", "xb", "bx"]
_Updating: TypeAlias = Literal["rb+", "r+b", "+rb", "br+", "b+r", "+br", "wb+", "w+b", "+wb", "bw+", "b+w", "+bw", "ab+", "a+b",
                               "+ab", "ba+", "b+a", "+ba", "xb+", "x+b", "+xb", "bx+", "b+x", "+bx"]


class UnsupportedOperation(NotImplementedError):
    """An exception that is raised when an unsupported operation is attempted.
    """


def _text_of(arg: "str | PurePath | os.PathLike[str]", windows: bool) -> str:
    """An argument's text, for a path of Windows' or of POSIX's."""
    if isinstance(arg, str):
        return arg
    if isinstance(arg, PurePath):
        # GH-103631: Convert separators for backwards compatibility.
        return arg.as_posix() if arg._windows and not windows else arg._str
    return arg.__fspath__()


def _format(windows: bool, drv: str, root: str, tail: list[str]) -> str:
    sep = "\\" if windows else "/"
    joined = sep.join(tail)
    if drv or root:
        return drv + root + joined
    if tail and windows and ntpath.splitdrive(tail[0])[0]:
        return "." + sep + joined
    return joined


class PurePath:
    """Base class for manipulating paths without I/O.

    PurePath represents a filesystem path and offers operations which
    don't imply any actual filesystem I/O.  Depending on your system,
    instantiating a PurePath will return either a PurePosixPath or a
    PureWindowsPath object.  You can also instantiate either of these classes
    directly, regardless of your system.
    """

    def __init__(self, *args: "str | PurePath | os.PathLike[str]") -> None:
        self._windows = False
        self._drv = ""
        self._root = ""
        self._str = "."
        empty: list[str] = []
        self._tail = empty
        windows = self._is_windows()
        self._windows = windows
        if not args:
            return
        path = ""
        first = True
        for arg in args:
            piece = _text_of(arg, windows)
            if first:
                path = piece
                first = False
            else:
                path = ntpath.join(path, piece) if windows else posixpath.join(path, piece)
        drv = ""
        root = ""
        rel = path
        sep = "/"
        if windows:
            sep = "\\"
            path = path.replace("/", sep)
            drv, root, rel = ntpath.splitroot(path)
            if not root and drv.startswith(sep) and not drv.endswith(sep):
                drv_parts = drv.split(sep)
                if len(drv_parts) == 4 and drv_parts[2] != "?" and drv_parts[2] != ".":
                    # e.g. //server/share
                    root = sep
                elif len(drv_parts) == 6:
                    # e.g. //?/unc/server/share
                    root = sep
        elif path[:1] == "/":
            drv, root, rel = posixpath.splitroot(path)
        self._drv = drv
        self._root = root
        self._tail = [x for x in rel.split(sep) if x and x != "."]
        shown = _format(windows, drv, root, self._tail)
        self._str = shown if shown else "."

    def _is_windows(self) -> bool:
        return os.name == "nt"

    def _made(self, path: str) -> Self:
        return type(self)(path)

    def _of_parts(self, drv: str, root: str, tail: list[str]) -> Self:
        return self._made(_format(self._windows, drv, root, tail))

    def _joined(self, others: "list[str | PurePath | os.PathLike[str]]") -> str:
        path = self._str
        for other in others:
            piece = _text_of(other, self._windows)
            path = ntpath.join(path, piece) if self._windows else posixpath.join(path, piece)
        return path

    def with_segments(self, *pathsegments: "str | PurePath | os.PathLike[str]") -> Self:
        """Construct a new path object from any number of path-like objects.
        Subclasses may override this method to customize how new path objects
        are created from methods like `iterdir()`."""
        path = ""
        for i, segment in enumerate(pathsegments):
            piece = _text_of(segment, self._windows)
            path = piece if i == 0 else ntpath.join(path, piece) if self._windows else posixpath.join(path, piece)
        return self._made(path)

    def joinpath(self, *pathsegments: "str | PurePath | os.PathLike[str]") -> Self:
        """Combine this path with one or several arguments, and return a
        new path representing either a subpath (if all arguments are relative
        paths) or a totally different path (if one of the arguments is
        anchored)."""
        return self._made(self._joined(list(pathsegments)))

    def __truediv__(self, key: "str | PurePath | os.PathLike[str]") -> Self:
        return self._made(self._joined([key]))

    def __rtruediv__(self, key: "str | PurePath | os.PathLike[str]") -> Self:
        piece = _text_of(key, self._windows)
        return self._made(ntpath.join(piece, self._str) if self._windows else posixpath.join(piece, self._str))

    def _kind(self) -> str:
        """The class's name in CPython."""
        name = type(self).__name__
        if name == "Path":
            return "WindowsPath" if self._windows else "PosixPath"
        if name == "PurePath":
            return "PureWindowsPath" if self._windows else "PurePosixPath"
        return name

    def __repr__(self) -> str:
        return f"{self._kind()}({self.as_posix()!r})"

    def __fspath__(self) -> str:
        return self._str

    def __str__(self) -> str:
        """Return the string representation of the path, suitable for
        passing to system calls."""
        return self._str

    def _normcase(self) -> str:
        return self._str.lower() if self._windows else self._str

    def __hash__(self) -> int:
        return hash(self._normcase())

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, PurePath):
            return NotImplemented
        return self._windows == other._windows and self._normcase() == other._normcase()

    def _compared(self, other: "PurePath") -> int:
        if self._windows != other._windows:
            raise TypeError(f"'<' not supported between instances of '{self._kind()}' and '{other._kind()}'")
        sep = "\\" if self._windows else "/"
        a = self._normcase().split(sep)
        b = other._normcase().split(sep)
        return -1 if a < b else 1 if b < a else 0

    def _snk_sort_key(self) -> list[str]:
        """What sorted() compares (Check.own_sort_key)."""
        return self._normcase().split("\\" if self._windows else "/")

    def __lt__(self, other: "PurePath") -> bool:
        return self._compared(other) < 0

    def __le__(self, other: "PurePath") -> bool:
        return self._compared(other) <= 0

    def __gt__(self, other: "PurePath") -> bool:
        return self._compared(other) > 0

    def __ge__(self, other: "PurePath") -> bool:
        return self._compared(other) >= 0

    def as_posix(self) -> str:
        """Return the string representation of the path with forward (/)
        slashes."""
        return self._str.replace("\\", "/") if self._windows else self._str

    @property
    def drive(self) -> str:
        """The drive prefix (letter or UNC path), if any."""
        return self._drv

    @property
    def root(self) -> str:
        """The root of the path, if any."""
        return self._root

    @property
    def anchor(self) -> str:
        """The concatenation of the drive and root, or ''."""
        return self._drv + self._root

    @property
    def parts(self) -> tuple[str, ...]:
        """An object providing sequence-like access to the
        components in the filesystem path."""
        anchor = self._drv + self._root
        return tuple([anchor] + self._tail) if anchor else tuple(self._tail)

    @property
    def parent(self) -> Self:
        """The logical parent of the path."""
        if not self._tail:
            return self
        return self._of_parts(self._drv, self._root, self._tail[:-1])

    @property
    def parents(self) -> tuple["PurePath", ...]:
        """A sequence of this path's logical parents."""
        found: list[PurePath] = []
        for n in range(len(self._tail) - 1, -1, -1):
            found.append(self._of_parts(self._drv, self._root, self._tail[:n]))
        return tuple(found)

    @property
    def name(self) -> str:
        """The final path component, if any."""
        return self._tail[-1] if self._tail else ""

    def with_name(self, name: str) -> Self:
        """Return a new path with the file name changed."""
        if not name or name == "." or "/" in name or (self._windows and "\\" in name):
            raise ValueError(f"Invalid name {name!r}")
        if not self._tail:
            raise ValueError(f"{self!r} has an empty name")
        return self._of_parts(self._drv, self._root, self._tail[:-1] + [name])

    def with_stem(self, stem: str) -> Self:
        """Return a new path with the stem changed."""
        suffix = self.suffix
        if not suffix:
            return self.with_name(stem)
        if not stem:
            # If the suffix is non-empty, we can't make the stem empty.
            raise ValueError(f"{self!r} has a non-empty suffix")
        return self.with_name(stem + suffix)

    def with_suffix(self, suffix: str) -> Self:
        """Return a new path with the file suffix changed.  If the path
        has no suffix, add given suffix.  If the given suffix is an empty
        string, remove the suffix from the path."""
        stem = self.stem
        if not stem:
            # If the stem is empty, we can't make the suffix non-empty.
            raise ValueError(f"{self!r} has an empty name")
        if suffix and not suffix.startswith("."):
            raise ValueError(f"Invalid suffix {suffix!r}")
        return self.with_name(stem + suffix)

    @property
    def stem(self) -> str:
        """The final path component, minus its last suffix."""
        name = self.name
        i = name.rfind(".")
        if i != -1:
            stem = name[:i]
            # Stem must contain at least one non-dot character.
            if stem.lstrip("."):
                return stem
        return name

    @property
    def suffix(self) -> str:
        """
        The final component's last suffix, if any.

        This includes the leading period. For example: '.txt'
        """
        name = self.name.lstrip(".")
        i = name.rfind(".")
        return name[i:] if i != -1 else ""

    @property
    def suffixes(self) -> list[str]:
        """
        A list of the final component's suffixes, if any.

        These include the leading periods. For example: ['.tar', '.gz']
        """
        return ["." + ext for ext in self.name.lstrip(".").split(".")[1:]]

    def _starts_with(self, other: "PurePath") -> bool:
        """Whether other is this path or one of its parents."""
        n = len(other._tail)
        if n > len(self._tail) or self._windows != other._windows:
            return False
        return self._of_parts(self._drv, self._root, self._tail[:n]) == other

    def relative_to(self, other: "str | PurePath | os.PathLike[str]", *, walk_up: bool = False) -> Self:
        """Return the relative path to another path identified by the passed
        arguments.  If the operation is not possible (because this is not
        related to the other path), raise ValueError.

        The *walk_up* parameter controls whether `..` may be used to resolve
        the path."""
        top: PurePath = other if isinstance(other, PurePath) else self.with_segments(other)
        above = top
        step = 0
        while not self._starts_with(above):
            if not walk_up:
                raise ValueError(f"{str(self)!r} is not in the subpath of {str(top)!r}")
            if above.name == "..":
                raise ValueError(f"'..' segment in {str(top)!r} cannot be walked")
            if not above._tail:
                raise ValueError(f"{str(self)!r} and {str(top)!r} have different anchors")
            above = above.parent
            step += 1
        return self._of_parts("", "", [".."] * step + self._tail[len(above._tail):])

    def is_relative_to(self, other: "str | PurePath | os.PathLike[str]") -> bool:
        """Return True if the path is relative to another path or False."""
        return self._starts_with(other if isinstance(other, PurePath) else self.with_segments(other))

    def is_absolute(self) -> bool:
        """True if the path is absolute (has both a root and, if applicable,
        a drive)."""
        return ntpath.isabs(self._str) if self._windows else self._root != ""

    def as_uri(self) -> str:
        """Return the path as a URI."""
        if not self.is_absolute():
            raise ValueError("relative paths can't be expressed as file URIs")
        path = self.as_posix()
        if len(self._drv) == 2 and self._drv[1] == ":":
            # It's a path on a local drive => 'file:///c:/a/b'
            return "file:///" + self._drv + _quoted(path[2:])
        if self._drv:
            # It's a path on a network drive => 'file://host/share/a/b'
            return "file:" + _quoted(path)
        # It's a posix path => 'file:///etc/hosts'
        return "file://" + _quoted(path)

    def _folds(self, case_sensitive: bool | None) -> bool:
        return self._windows if case_sensitive is None else not case_sensitive

    def full_match(self, pattern: "str | PurePath | os.PathLike[str]", *, case_sensitive: bool | None = None) -> bool:
        """Return True if this path matches the given glob-style pattern. The
        pattern is matched against the entire path."""
        given: PurePath = pattern if isinstance(pattern, PurePath) else self.with_segments(pattern)
        # The string representation of an empty path is a single dot ('.'). Empty
        # paths shouldn't match wildcards, so we change it to the empty string.
        path = "" if self._str == "." else self._str
        whole = "" if given._str == "." else given._str
        return match_parts(path, whole, "\\" if self._windows else "/", self._folds(case_sensitive), True)

    def match(self, path_pattern: "str | PurePath | os.PathLike[str]", *, case_sensitive: bool | None = None) -> bool:
        """Return True if this path matches the given pattern. If the pattern is
        relative, matching is done from the right; otherwise, the entire path
        is matched. The recursive wildcard '**' is *not* supported by this
        method."""
        given: PurePath = path_pattern if isinstance(path_pattern, PurePath) else self.with_segments(path_pattern)
        fold = self._folds(case_sensitive)
        path_parts = list(self.parts)
        pattern_parts = list(given.parts)
        if not pattern_parts:
            raise ValueError("empty pattern")
        extra = len(path_parts) - len(pattern_parts)
        if extra < 0 or (extra > 0 and given.anchor):
            return False
        for i in range(len(pattern_parts)):
            if not Pattern(pattern_parts[i], fold, "\\" if self._windows else "/").matches(path_parts[extra + i]):
                return False
        return True


def _quoted(path: str) -> str:
    safe = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~/"
    found: list[str] = []
    for b in os.fsencode(path):
        c = chr(b)
        found.append(c if c in safe else f"%{b:02X}")
    return "".join(found)


class PurePosixPath(PurePath):
    """PurePath subclass for non-Windows systems.

    On a POSIX system, instantiating a PurePath should return this object.
    However, you can also instantiate it directly on any system.
    """

    def _is_windows(self) -> bool:
        return False


class PureWindowsPath(PurePath):
    """PurePath subclass for Windows systems.

    On a Windows system, instantiating a PurePath should return this object.
    However, you can also instantiate it directly on any system.
    """

    def _is_windows(self) -> bool:
        return True


class Path(PurePath):
    """PurePath subclass that can make system calls.

    Path represents a filesystem path but unlike PurePath, also offers
    methods to do system calls on path objects. Depending on your system,
    instantiating a Path will return either a PosixPath or a WindowsPath
    object. You can also instantiate a PosixPath or WindowsPath directly,
    but cannot instantiate a WindowsPath on a POSIX system or vice versa.
    """

    @property
    def _snk_narrow_parents(self) -> tuple["Path", ...]:
        """A sequence of this path's logical parents, as Paths (Types.member_ty)."""
        found: list[Path] = []
        for n in range(len(self._tail) - 1, -1, -1):
            found.append(self._of_parts(self._drv, self._root, self._tail[:n]))
        return tuple(found)

    @classmethod
    def cwd(cls) -> Self:
        """Return a new path pointing to the current working directory."""
        return cls(os.getcwd())

    @classmethod
    def home(cls) -> Self:
        """Return a new path pointing to expanduser('~').
        """
        homedir = os.path.expanduser("~")
        if homedir == "~":
            raise RuntimeError("Could not determine home directory.")
        return cls(homedir)

    def stat(self, *, follow_symlinks: bool = True) -> os.stat_result:
        """Return the result of the stat() system call on this path, like
        os.stat() does."""
        return os.stat(self._str, follow_symlinks=follow_symlinks)

    def lstat(self) -> os.stat_result:
        """Like stat(), except if the path points to a symlink, the symlink's
        status information is returned, rather than its target's."""
        return os.lstat(self._str)

    def _mode(self, follow_symlinks: bool) -> int:
        try:
            return os.stat(self._str, follow_symlinks=follow_symlinks).st_mode
        except (OSError, ValueError):
            return 0

    def exists(self, *, follow_symlinks: bool = True) -> bool:
        """Whether this path exists.

        This method normally follows symlinks; to check whether a symlink exists,
        add the argument follow_symlinks=False."""
        return os.path.exists(self._str) if follow_symlinks else os.path.lexists(self._str)

    def is_dir(self, *, follow_symlinks: bool = True) -> bool:
        """Whether this path is a directory."""
        return stat.S_ISDIR(self._mode(follow_symlinks))

    def is_file(self, *, follow_symlinks: bool = True) -> bool:
        """Whether this path is a regular file (also True for symlinks pointing
        to regular files)."""
        return stat.S_ISREG(self._mode(follow_symlinks))

    def is_mount(self) -> bool:
        """Check if this path is a mount point"""
        return os.path.ismount(self._str)

    def is_junction(self) -> bool:
        """
        Whether this path is a junction.
        """
        return os.path.isjunction(self._str)

    def is_symlink(self) -> bool:
        """Whether this path is a symbolic link."""
        return os.path.islink(self._str)

    def is_block_device(self) -> bool:
        """Whether this path is a block device."""
        return stat.S_ISBLK(self._mode(True))

    def is_char_device(self) -> bool:
        """Whether this path is a character device."""
        return stat.S_ISCHR(self._mode(True))

    def is_fifo(self) -> bool:
        """Whether this path is a FIFO."""
        return stat.S_ISFIFO(self._mode(True))

    def is_socket(self) -> bool:
        """Whether this path is a socket."""
        return stat.S_ISSOCK(self._mode(True))

    def samefile(self, other_path: StrPath) -> bool:
        """Return whether other_path is the same or not as this file
        (as returned by os.path.samefile())."""
        return os.path.samestat(os.stat(self._str), os.stat(other_path))

    def read_bytes(self) -> bytes:
        """Open the file in bytes mode, read it, and close the file."""
        with FileIO(self._str, "rb") as f:
            return f.read()

    def open(self, mode: str = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
             newline: str | None = None) -> TextIOWrapper | FileIO | BufferedReader | BufferedWriter | BufferedRandom:
        """Open the file pointed to by this path and return a file object, as
        the built-in open() function does."""
        # (of a path whose type is known when it runs: a call of a Path's is _snk_method_open's)
        return open_as(self._str, mode, buffering, encoding, errors, newline, True)

    def read_text(self, encoding: str | None = None, errors: str | None = None, newline: str | None = None) -> str:
        """Open the file in text mode, read it, and close the file."""
        with _snk_method_open(self, "r", -1, encoding, errors, newline) as f:
            return f.read()

    def write_bytes(self, data: bytes) -> int:
        """Open the file in bytes mode, write to it, and close the file."""
        with BufferedWriter(FileIO(self._str, "wb")) as f:
            return f.write(data)

    def write_text(self, data: str, encoding: str | None = None, errors: str | None = None, newline: str | None = None) -> int:
        """Open the file in text mode, write to it, and close the file."""
        with _snk_method_open(self, "w", -1, encoding, errors, newline) as f:
            return f.write(data)

    def _child(self, name: str) -> Self:
        """The path of the entry `name` of this directory, a name of one part"""
        cls = type(self)
        if cls is not Path and cls is not PosixPath and cls is not WindowsPath:   # a class whose __init__ may take other arguments
            return self._made(name if self._str == "." else os.path.join(self._str, name))
        made = cls()
        made._drv = self._drv
        made._root = self._root
        made._tail = [*self._tail, name]
        shown = self._str
        made._str = name if shown == "." else shown + name if not self._tail else shown + os.path.sep + name
        return made

    def iterdir(self) -> Iterator["Path"]:
        """Yield path objects of the directory contents.

        The children are yielded in arbitrary order, and the
        special entries '.' and '..' are not included."""
        found: list[Path] = []
        for name in os.listdir(self._str):
            found.append(self._child(name))
        return iter(found)

    def _pattern_parts(self, pattern: str) -> list[str]:
        drv, root, rel = os.path.splitroot(pattern)
        if root or drv:
            raise NotImplementedError("Non-relative patterns are unsupported")
        sep = os.path.sep
        if self._windows:
            rel = rel.replace("/", sep)
        parts = [x for x in rel.split(sep) if x and x != "."]
        if not parts:
            raise ValueError(f"Unacceptable pattern: {pattern!r}")
        if rel.endswith(sep):
            # GH-65238: preserve trailing slash in glob patterns.
            parts.append("")
        return parts

    def _selected(self, parts: list[str], case_sensitive: bool | None, recurse_symlinks: bool) -> Iterator["Path"]:
        # a stated case is looked for among the names, as the file system's own is not known
        globber = Globber(os.path.sep, self._folds(case_sensitive), case_sensitive is not None, recurse_symlinks)
        start = os.path.join(self._str, "")
        if len(parts) == 1 and parts[0] and parts[0] != "**" and parts[0] != "..":
            for path in globber.select(start, parts, 0, False):
                yield self._child(path[len(start):])
            return
        for path in globber.select(start, parts, 0, False):
            yield self._made(path[2:] if self._str == "." else path)

    def glob(self, pattern: str, *, case_sensitive: bool | None = None, recurse_symlinks: bool = False) -> Iterator["Path"]:
        """Iterate over this subtree and yield all existing files (of any
        kind, including directories) matching the given relative pattern."""
        return self._selected(self._pattern_parts(pattern), case_sensitive, recurse_symlinks)

    def rglob(self, pattern: str, *, case_sensitive: bool | None = None, recurse_symlinks: bool = False) -> Iterator["Path"]:
        """Recursively yield all existing files (of any kind, including
        directories) matching the given relative pattern, anywhere in
        this subtree."""
        return self._selected(self._pattern_parts(os.path.join("**", pattern)), case_sensitive, recurse_symlinks)

    def walk(self, top_down: bool = True, on_error: Callable[[OSError], None] | None = None,
             follow_symlinks: bool = False) -> Iterator[tuple["Path", list[str], list[str]]]:
        """Walk the directory tree from this directory, similar to os.walk()."""
        # (a link to a directory is among the files unless links are followed)
        left: list[tuple[str, tuple[list[str], list[str]] | None]] = [(self._str, None)]
        while left:
            here, listed = left.pop()
            if listed is not None:
                yield self._made(here), listed[0], listed[1]
                continue
            dirs: list[str] = []
            files: list[str] = []
            try:
                for entry in os.scandir(here):
                    if entry.is_dir(follow_symlinks=follow_symlinks):
                        dirs.append(entry.name)
                    else:
                        files.append(entry.name)
            except OSError as e:
                if on_error is not None:
                    on_error(e)
                continue
            if top_down:
                yield self._made(here), dirs, files
            else:
                left.append((here, (dirs, files)))
            for name in reversed(dirs):
                left.append((name if here == "." else os.path.join(here, name), None))

    def absolute(self) -> Self:
        """Return an absolute version of this path
        No normalization or symlink resolution is performed.

        Use resolve() to resolve symlinks and remove '..' segments."""
        if self.is_absolute():
            return self
        if self._root:
            return self._of_parts(os.path.splitdrive(os.getcwd())[0], self._root, self._tail)
        # There is a CWD on each drive-letter drive.
        cwd = os.path.abspath(self._drv) if self._drv else os.getcwd()
        return self._made(os.path.join(cwd, os.path.sep.join(self._tail)))

    def resolve(self, strict: bool = False) -> Self:
        """
        Make the path absolute, resolving all symlinks on the way and also
        normalizing it.
        """
        return self._made(os.path.realpath(self._str, strict=strict))

    def readlink(self) -> Self:
        """
        Return the path to which the symbolic link points.
        """
        return self._made(os.readlink(self._str))

    def touch(self, mode: int = 0o666, exist_ok: bool = True) -> None:
        """Create this file with the given access mode, if it doesn't exist."""
        if exist_ok:
            # First try to bump modification time
            # Implementation note: GNU touch uses the UTIME_NOW option of
            # the utimensat() / futimens() functions.
            try:
                os.utime(self._str, None)
                return
            except OSError:
                pass
        os.close(os.open(self._str, os.O_CREAT | os.O_WRONLY | (0 if exist_ok else os.O_EXCL), mode))

    def mkdir(self, mode: int = 0o777, parents: bool = False, exist_ok: bool = False) -> None:
        """Create a new directory at this given path."""
        try:
            os.mkdir(self._str, mode)
        except FileNotFoundError:
            if not parents or not self._tail:
                raise
            self.parent.mkdir(parents=True, exist_ok=True)
            self.mkdir(mode, parents=False, exist_ok=exist_ok)
        except OSError:
            # Cannot rely on checking for EEXIST, since the operating system
            # could give priority to other errors like EACCES or EROFS
            if not exist_ok or not self.is_dir():
                raise

    def chmod(self, mode: int) -> None:
        """Change the permissions of the path, like os.chmod()."""
        os.chmod(self._str, mode)

    def unlink(self, missing_ok: bool = False) -> None:
        """Remove this file or link.
        If the path is a directory, use rmdir() instead."""
        try:
            os.unlink(self._str)
        except FileNotFoundError:
            if not missing_ok:
                raise

    def rmdir(self) -> None:
        """Remove this directory.  The directory must be empty."""
        os.rmdir(self._str)

    def rename(self, target: StrPath) -> Self:
        """Rename this path to the target path.

        The target path may be absolute or relative. Relative paths are
        interpreted relative to the current working directory, *not* the
        directory of the Path object.

        Returns the new Path instance pointing to the target path."""
        os.rename(self._str, target)
        return self.with_segments(target)

    def replace(self, target: StrPath) -> Self:
        """Rename this path to the target path, overwriting if that path exists.

        The target path may be absolute or relative. Relative paths are
        interpreted relative to the current working directory, *not* the
        directory of the Path object.

        Returns the new Path instance pointing to the target path."""
        os.replace(self._str, target)
        return self.with_segments(target)

    def _refuse(self, why: str, target: PurePath) -> OSError:
        return OSError(22, why, str(self), None, str(target))

    def _distinct(self, target: PurePath) -> None:
        """An error where the target is this path, or is in it."""
        if self == target:
            raise self._refuse("Source and target are the same path", target)
        if target.is_relative_to(self):
            raise self._refuse("Source path is a parent of target path", target)

    def _different(self, target: "Path") -> None:
        """An error where the two are one file."""
        try:
            same = self.samefile(target)
        except OSError:
            same = False
        if same:
            raise self._refuse("Source and target are the same file", target)

    def _copy(self, target: str, follow_symlinks: bool, preserve_metadata: bool) -> None:
        if not follow_symlinks and self.is_symlink():
            os.symlink(os.readlink(self._str), target, self.is_dir())
            return
        if self.is_dir():
            os.mkdir(target)
            for child in self.iterdir():
                child._copy(os.path.join(target, child.name), follow_symlinks, preserve_metadata)
        else:
            self._different(Path(target))
            shutil.copyfile(self._str, target)
        if preserve_metadata:
            shutil.copystat(self._str, target)

    def _into(self, target_dir: StrPath) -> str:
        if not self.name:
            raise ValueError(f"{self!r} has an empty name")
        return os.path.join(target_dir, self.name)

    def copy(self, target: StrPath, *, follow_symlinks: bool = True, preserve_metadata: bool = False) -> Self:
        """Recursively copy this file or directory tree to the given destination."""
        to = self.with_segments(target)
        self._distinct(to)
        self._copy(to._str, follow_symlinks, preserve_metadata)
        return to

    def copy_into(self, target_dir: StrPath, *, follow_symlinks: bool = True, preserve_metadata: bool = False) -> Self:
        """Copy this file or directory tree into the given existing directory."""
        return self.copy(self._into(target_dir), follow_symlinks=follow_symlinks, preserve_metadata=preserve_metadata)

    def move(self, target: StrPath) -> Self:
        """Recursively move this file or directory tree to the given destination."""
        to = self.with_segments(target)
        self._different(to)
        try:
            os.replace(self._str, to._str)
            return to
        except OSError as err:
            if err.errno != 18:   # EXDEV, another file system
                raise
        self._distinct(to)
        self._copy(to._str, False, True)
        if self.is_dir() and not self.is_symlink():
            shutil.rmtree(self._str)
        else:
            self.unlink()
        return to

    def move_into(self, target_dir: StrPath) -> Self:
        """Move this file or directory tree into the given existing directory."""
        return self.move(self._into(target_dir))

    def symlink_to(self, target: StrPath, target_is_directory: bool = False) -> None:
        """Make this path a symlink pointing to the target path.
        Note the order of arguments (link, target) is the reverse of os.symlink."""
        os.symlink(target, self._str, target_is_directory)

    def hardlink_to(self, target: StrPath) -> None:
        """Make this path a hard link pointing to the same file as *target*.

        Note the order of arguments (self, target) is the reverse of os.link's."""
        os.link(target, self._str)

    def expanduser(self) -> Self:
        """ Return a new path with expanded ~ and ~user constructs
        (as returned by os.path.expanduser)
        """
        if not self._drv and not self._root and self._tail and self._tail[0][:1] == "~":
            homedir = os.path.expanduser(self._tail[0])
            if homedir[:1] == "~":
                raise RuntimeError("Could not determine home directory.")
            return self._made(os.path.join(homedir, os.path.sep.join(self._tail[1:])))
        return self


# Path.open(): written before methods could be overloaded, so the compiler calls this one (Check.object_method_call)
@overload
def _snk_method_open(self: Path, mode: _Text = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
         newline: str | None = None) -> TextIOWrapper: ...
@overload
def _snk_method_open(self: Path, mode: _Reading, buffering: Literal[0], encoding: None = None, errors: None = None, newline: None = None) -> FileIO: ...
@overload
def _snk_method_open(self: Path, mode: _Writing, buffering: Literal[0], encoding: None = None, errors: None = None, newline: None = None) -> FileIO: ...
@overload
def _snk_method_open(self: Path, mode: _Updating, buffering: Literal[0], encoding: None = None, errors: None = None, newline: None = None) -> FileIO: ...
@overload
def _snk_method_open(self: Path, mode: _Reading, buffering: int = -1, encoding: None = None, errors: None = None, newline: None = None) -> BufferedReader: ...
@overload
def _snk_method_open(self: Path, mode: _Writing, buffering: int = -1, encoding: None = None, errors: None = None, newline: None = None) -> BufferedWriter: ...
@overload
def _snk_method_open(self: Path, mode: _Updating, buffering: int = -1, encoding: None = None, errors: None = None, newline: None = None) -> BufferedRandom: ...
def _snk_method_open(self: Path, mode: str = "r", buffering: int = -1, encoding: str | None = None, errors: str | None = None,
         newline: str | None = None) -> TextIOWrapper | FileIO | BufferedReader | BufferedWriter | BufferedRandom:
    """Open the file pointed to by this path and return a file object, as
    the built-in open() function does."""
    return open_as(self._str, mode, buffering, encoding, errors, newline, True)


class PosixPath(Path):
    """Path subclass for non-Windows systems.

    On a POSIX system, instantiating a Path should return this object.
    """

    def _is_windows(self) -> bool:
        if os.name == "nt":
            raise NotImplementedError("cannot instantiate 'PosixPath' on your system")
        return False


class WindowsPath(Path):
    """Path subclass for Windows systems.

    On a Windows system, instantiating a Path should return this object.
    """

    def _is_windows(self) -> bool:
        if os.name != "nt":
            raise NotImplementedError("cannot instantiate 'WindowsPath' on your system")
        return True
