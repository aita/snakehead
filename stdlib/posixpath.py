# SPDX-License-Identifier: MIT AND PSF-2.0
"""Common operations on Posix pathnames.

Snakehead: the functions that only read the string, of str paths: join, split, splitext,
splitroot, splitdrive, basename, dirname, normpath, normcase, isabs, commonpath and
commonprefix, and the constants. A program has no file system of its own, so nothing that
asks one is there (exists, getsize, abspath, relpath, realpath, expanduser, ...); bytes and
os.PathLike are not taken.

Lib/posixpath.py and Lib/genericpath.py of CPython 3.14.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; of str.
"""

from typing import Final

__all__ = ["normcase", "isabs", "join", "splitdrive", "splitroot", "split", "splitext", "basename",
           "dirname", "commonprefix", "normpath", "commonpath", "curdir", "pardir", "sep", "pathsep",
           "defpath", "extsep", "devnull"]

curdir: Final = "."
pardir: Final = ".."
extsep: Final = "."
sep: Final = "/"
pathsep: Final = ":"
defpath: Final = "/bin:/usr/bin"
devnull: Final = "/dev/null"


def normcase(s: str) -> str:
    """Normalize case of pathname.  Has no effect under Posix"""
    return s


def isabs(s: str) -> bool:
    """Test whether a path is absolute"""
    return s.startswith("/")


def join(a: str, /, *p: str) -> str:
    """Join two or more pathname components, inserting '/' as needed.
    If any component is an absolute path, all previous path components
    will be discarded.  An empty last part will result in a path that
    ends with a separator."""
    path = a
    for b in p:
        if b.startswith("/") or not path:
            path = b
        elif path.endswith("/"):
            path += b
        else:
            path += "/" + b
    return path


def splitroot(p: str, /) -> tuple[str, str, str]:
    """Split a pathname into drive, root and tail. The drive is always empty on Posix."""
    if not p.startswith("/"):
        return "", "", p
    # two slashes, and no more, are a root of their own
    if not p.startswith("//") or p.startswith("///"):
        return "", "/", p[1:]
    return "", "//", p[2:]


def splitdrive(p: str) -> tuple[str, str]:
    """Split a pathname into drive and path.  On Posix, the drive is always empty."""
    return "", p


def split(p: str) -> tuple[str, str]:
    """Split a pathname.  Returns tuple "(head, tail)" where "tail" is
    everything after the final slash.  Either part may be empty."""
    i = p.rfind("/") + 1
    head, tail = p[:i], p[i:]
    if head and head != "/" * len(head):
        head = head.rstrip("/")
    return head, tail


def splitext(p: str) -> tuple[str, str]:
    """Split the extension from a pathname.

    Extension is everything from the last dot to the end, ignoring
    leading dots.  Returns "(root, ext)"; ext may be empty."""
    sep_index = p.rfind("/")
    dot_index = p.rfind(".")
    if dot_index > sep_index:
        # skip all leading dots
        filename_index = sep_index + 1
        while filename_index < dot_index:
            if p[filename_index:filename_index + 1] != ".":
                return p[:dot_index], p[dot_index:]
            filename_index += 1
    return p, ""


def basename(p: str) -> str:
    """Returns the final component of a pathname"""
    return p[p.rfind("/") + 1:]


def dirname(p: str) -> str:
    """Returns the directory component of a pathname"""
    return split(p)[0]


def normpath(path: str) -> str:
    """Normalize path, eliminating double slashes, etc."""
    if not path:
        return "."
    initial_slashes = splitroot(path)[1]
    new_comps: list[str] = []
    for comp in path.split("/"):
        if not comp or comp == ".":
            continue
        if comp != ".." or (not initial_slashes and not new_comps) or (new_comps and new_comps[-1] == ".."):
            new_comps.append(comp)
        elif new_comps:
            new_comps.pop()
    out = initial_slashes + "/".join(new_comps)
    return out if out else "."


def commonpath(paths: list[str]) -> str:
    """Given a sequence of path names, returns the longest common sub-path."""
    if not paths:
        raise ValueError("commonpath() arg is an empty sequence")
    absolute = paths[0].startswith("/")
    split_paths: list[list[str]] = []
    for path in paths:
        if path.startswith("/") != absolute:
            raise ValueError("Can't mix absolute and relative paths")
        split_paths.append([c for c in path.split("/") if c and c != "."])
    s1 = min(split_paths)
    s2 = max(split_paths)
    common = s1
    for i, c in enumerate(s1):
        if c != s2[i]:
            common = s1[:i]
            break
    prefix = "/" if absolute else ""
    return prefix + "/".join(common)


def commonprefix(m: list[str]) -> str:
    """Given a list of pathnames, returns the longest common leading component"""
    if not m:
        return ""
    s1 = min(m)
    s2 = max(m)
    for i, c in enumerate(s1):
        if c != s2[i]:
            return s1[:i]
    return s1
