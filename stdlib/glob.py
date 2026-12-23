# SPDX-License-Identifier: MIT AND PSF-2.0
"""Filename globbing utility.

This is CPython 3.14's Lib/glob.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: paths are strs; no dir_fd; matched without a regular expression, so translate() is not here.
"""

import os
from collections.abc import Iterator

from snakehead_files import StrPath
from snakehead_glob import Pattern
from snakehead_glob import has_magic as has_magic

__all__ = ["escape", "glob", "iglob"]


def glob(pathname: str, *, root_dir: StrPath | None = None, recursive: bool = False,
         include_hidden: bool = False) -> list[str]:
    """Return a list of paths matching a `pathname` pattern.

    The pattern may contain simple shell-style wildcards a la
    fnmatch. Unlike fnmatch, filenames starting with a
    dot are special cases that are not matched by '*' and '?'
    patterns by default.

    The order of the returned list is undefined. Sort it if you need a
    particular order.

    If `root_dir` is not None, it should be a path-like object specifying
    the root directory for searching.  It has the same effect as changing
    the current directory before calling it (without actually changing it).
    If pathname is relative, the result will contain paths relative to
    `root_dir`.

    If `include_hidden` is true, the patterns '*', '?', '**'  will match
    hidden directories.

    If `recursive` is true, the pattern '**' will match any files and
    zero or more directories and subdirectories.
    """
    return list(iglob(pathname, root_dir=root_dir, recursive=recursive, include_hidden=include_hidden))


def iglob(pathname: str, *, root_dir: StrPath | None = None, recursive: bool = False,
          include_hidden: bool = False) -> Iterator[str]:
    """Return an iterator which yields the paths matching a `pathname` pattern.

    The pattern may contain simple shell-style wildcards a la
    fnmatch. However, unlike fnmatch, filenames starting with a
    dot are special cases that are not matched by '*' and '?'
    patterns.

    The order of the returned paths is undefined. Sort them if you need a
    particular order.

    If `root_dir` is not None, it should be a path-like object specifying
    the root directory for searching.  It has the same effect as changing
    the current directory before calling it (without actually changing it).
    If pathname is relative, the result will contain paths relative to
    `root_dir`.

    If `include_hidden` is true, the patterns '*', '?', '**'  will match
    hidden directories.

    If `recursive` is true, the pattern '**' will match any files and
    zero or more directories and subdirectories.
    """
    root = "" if root_dir is None else os.fspath(root_dir)
    # (the first name is the empty string where the pattern starts with **)
    skip = not pathname or (recursive and pathname[:2] == "**")
    first = True
    for found in _iglob(pathname, root, recursive, False, include_hidden):
        if not (first and skip and not found):
            yield found
        first = False


def _iglob(pathname: str, root_dir: str, recursive: bool, dironly: bool, include_hidden: bool) -> Iterator[str]:
    dirname, basename = os.path.split(pathname)
    if not has_magic(pathname):
        if basename:
            if os.path.lexists(_join(root_dir, pathname)):
                yield pathname
        elif os.path.isdir(_join(root_dir, dirname)):
            # Patterns ending with a slash should match only directories
            yield pathname
        return
    if not dirname:
        for name in _glob_in(root_dir, basename, recursive, dironly, include_hidden):
            yield name
        return
    # `os.path.split()` returns the argument itself as a dirname if it is a
    # drive or UNC path.  Prevent an infinite recursion if a drive or UNC path
    # contains magic characters (i.e. r'\\?\C:').
    if dirname != pathname and has_magic(dirname):
        for found in _iglob(dirname, root_dir, recursive, True, include_hidden):
            for name in _glob_in(_join(root_dir, found), basename, recursive, dironly, include_hidden):
                yield os.path.join(found, name)
    else:
        for name in _glob_in(_join(root_dir, dirname), basename, recursive, dironly, include_hidden):
            yield os.path.join(dirname, name)


def _glob_in(dirname: str, basename: str, recursive: bool, dironly: bool, include_hidden: bool) -> list[str]:
    """The names, or for ** the paths, under a literal directory that match basename."""
    if not has_magic(basename):
        # `os.path.split()` returns an empty basename for paths ending with a
        # directory separator.  'q*x/' should match only directories.
        there = os.path.lexists(_join(dirname, basename)) if basename else os.path.isdir(dirname)
        return [basename] if there else []
    if recursive and basename == "**":
        found: list[str] = []
        if not dirname or os.path.isdir(dirname):
            found.append("")
        _below(found, dirname, "", dironly, include_hidden)
        return found
    hidden = include_hidden or basename[0] == "."
    pattern = Pattern(os.path.normcase(basename), False)
    return [name for name in _names(dirname, dironly)
            if (hidden or name[0] != ".") and pattern.matches(os.path.normcase(name))]


def _names(dirname: str, dironly: bool) -> list[str]:
    """The names in a directory, or its directories' alone."""
    try:
        return [entry.name for entry in os.scandir(dirname if dirname else os.curdir) if not dironly or entry.is_dir()]
    except OSError:
        return []


def _below(found: list[str], dirname: str, prefix: str, dironly: bool, include_hidden: bool) -> None:
    """Appends the paths under a directory, relative to the one the search began at."""
    for name in _names(dirname, dironly):
        if include_hidden or name[0] != ".":
            path = _join(prefix, name)
            found.append(path)
            _below(found, _join(dirname, name), path, dironly, include_hidden)


def _join(dirname: str, basename: str) -> str:
    # It is common if dirname or basename is empty
    if not dirname:
        return basename
    if not basename:
        return dirname
    return os.path.join(dirname, basename)


def escape(pathname: str) -> str:
    """Escape all special characters.
    """
    # Escaping is done by wrapping any of "*?[" between square brackets.
    # Metacharacters do not work in the drive part and shouldn't be escaped.
    drive, rest = os.path.splitdrive(pathname)
    return drive + "".join([f"[{c}]" if c in "*?[" else c for c in rest])
