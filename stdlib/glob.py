# SPDX-License-Identifier: MIT AND PSF-2.0
"""Filename globbing utility.

This is CPython 3.14's Lib/glob.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: paths are strs; no dir_fd; matched without a regular expression.
"""

import os
from collections.abc import Iterator

from snakehead_files import StrPath
from snakehead_pattern import SPECIAL, Pattern
from snakehead_pattern import has_magic as has_magic
from snakehead_pattern import translate_part

__all__ = ["escape", "glob", "iglob", "translate"]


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


def translate(pat: str, *, recursive: bool = False, include_hidden: bool = False, seps: str | None = None) -> str:
    """Translate a pathname with shell wildcards to a regular expression.

    If `recursive` is true, the pattern segment '**' will match any number
    of path segments.

    If `include_hidden` is true, wildcards can match path segments beginning
    with a dot ('.').

    If a str of separator characters is given to `seps`, they will be
    used to split the pattern into segments and match path separators.  If
    not given, os.path.sep and os.path.altsep (where available) are used.
    """
    used = [os.sep] if seps is None else [c for c in seps]
    altsep = os.altsep
    if seps is None and altsep is not None:
        used.append(altsep)
    escaped_seps = "".join(["\\" + s if s in SPECIAL else s for s in used])
    any_sep = f"[{escaped_seps}]" if len(used) > 1 else escaped_seps
    not_sep = f"[^{escaped_seps}]"
    if include_hidden:
        one_last_segment = f"{not_sep}+"
        one_segment = f"{one_last_segment}{any_sep}"
        any_segments = f"(?:.+{any_sep})?"
        any_last_segments = ".*"
    else:
        one_last_segment = f"[^{escaped_seps}.]{not_sep}*"
        one_segment = f"{one_last_segment}{any_sep}"
        any_segments = f"(?:{one_segment})*"
        any_last_segments = f"{any_segments}(?:{one_last_segment})?"

    results: list[str] = []
    for s in used[1:]:
        pat = pat.replace(s, used[0])
    parts = pat.split(used[0])
    last_part_idx = len(parts) - 1
    for idx, part in enumerate(parts):
        if part == "*":
            results.append(one_segment if idx < last_part_idx else one_last_segment)
        elif recursive and part == "**":
            if idx < last_part_idx:
                if parts[idx + 1] != "**":
                    results.append(any_segments)
            else:
                results.append(any_last_segments)
        else:
            if part:
                if not include_hidden and part[0] in "*?":
                    results.append(r"(?!\.)")
                results.extend(translate_part(part, f"{not_sep}*", not_sep)[0])
            if idx < last_part_idx:
                results.append(any_sep)
    res = "".join(results)
    return f"(?s:{res})\\z"
