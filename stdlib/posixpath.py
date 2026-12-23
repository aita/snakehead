# SPDX-License-Identifier: MIT AND PSF-2.0
"""posixpath: os.path on POSIX.

The code and the docstrings are CPython 3.14's Lib/posixpath.py and Lib/genericpath.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations;
strs alone; expandvars() read by hand, with no regular expression; no home directories of other
users (no pwd module); realpath() without ALLOW_MISSING.
"""

from errno import ELOOP, ENOTDIR

from snakehead_files import StrPath, fspath, path_error
from snakehead_osbase import environ, getcwd, lstat, readlink, stat, stat_result

__all__ = ["abspath", "basename", "commonpath", "commonprefix", "dirname", "exists", "expanduser", "expandvars", "getatime",
           "getctime", "getmtime", "getsize", "isabs", "isdir", "isfile", "islink", "ismount", "join", "lexists", "normcase",
           "normpath", "realpath", "relpath", "samefile", "samestat", "split", "splitdrive", "splitext", "splitroot"]


def normcase(s: StrPath) -> str:
    """Normalize case of pathname.  Has no effect under Posix"""
    return fspath(s)


def isabs(s: StrPath) -> bool:
    """Test whether a path is absolute"""
    return fspath(s).startswith("/")


def join(a: StrPath, *p: StrPath) -> str:
    """Join two or more pathname components, inserting '/' as needed.
    If any component is an absolute path, all previous path components
    will be discarded.  An empty last part will result in a path that
    ends with a separator."""
    path = fspath(a)
    for part in p:
        b = fspath(part)
        if b.startswith("/") or not path:
            path = b
        elif path.endswith("/"):
            path += b
        else:
            path += "/" + b
    return path


def split(p: StrPath) -> tuple[str, str]:
    """Split a pathname.  Returns tuple "(head, tail)" where "tail" is
    everything after the final slash.  Either part may be empty."""
    name = fspath(p)
    i = name.rfind("/") + 1
    head = name[:i]
    if head and head != "/" * len(head):
        head = head.rstrip("/")
    return head, name[i:]


def splitext(p: StrPath) -> tuple[str, str]:
    """Split the extension from a pathname.

    Extension is everything from the last dot to the end, ignoring
    leading dots.  Returns "(root, ext)"; ext may be empty."""
    name = fspath(p)
    start = name.rfind("/") + 1
    dot = name.rfind(".")
    if dot >= start:
        # skip all leading dots
        i = start
        while i < dot:
            if name[i] != ".":
                return name[:dot], name[dot:]
            i += 1
    return name, ""


def splitdrive(p: StrPath) -> tuple[str, str]:
    """Split a pathname into drive and path. On Posix, drive is always
    empty."""
    return "", fspath(p)


def splitroot(p: StrPath) -> tuple[str, str, str]:
    """Split a pathname into drive, root and tail.

    The tail contains anything after the root."""
    name = fspath(p)
    if not name.startswith("/"):
        return "", "", name
    if not name.startswith("//") or name.startswith("///"):
        return "", "/", name[1:]
    return "", "//", name[2:]


def basename(p: StrPath) -> str:
    """Returns the final component of a pathname"""
    name = fspath(p)
    return name[name.rfind("/") + 1 :]


def dirname(p: StrPath) -> str:
    """Returns the directory component of a pathname"""
    return split(p)[0]


def ismount(path: StrPath) -> bool:
    """Test whether a path is a mount point"""
    try:
        s1 = lstat(path)
    except (OSError, ValueError):
        return False
    if s1.st_mode & 0o170000 == 0o120000:
        return False
    try:
        s2 = lstat(realpath(join(path, "..")))
    except OSError:
        return False
    return s1.st_dev != s2.st_dev or s1.st_ino == s2.st_ino


def expanduser(path: StrPath) -> str:
    """Expand ~ and ~user constructions.  If user or $HOME is unknown,
    do nothing."""
    name = fspath(path)
    if not name.startswith("~"):
        return name
    i = name.find("/", 1)
    if i < 0:
        i = len(name)
    home = environ.get("HOME")
    if i != 1 or home is None:
        return name
    expanded = home.rstrip("/") + name[i:]
    return expanded if expanded else "/"


def _is_word(c: str) -> bool:
    return c == "_" or (c.isascii() and c.isalnum())


def expandvars(path: StrPath) -> str:
    """Expand shell variables of form $var and ${var}.  Unknown variables
    are left unchanged."""
    name = fspath(path)
    if "$" not in name:
        return name
    parts: list[str] = []
    i = 0
    n = len(name)
    while i < n:
        if name[i] != "$":
            parts.append(name[i])
            i += 1
            continue
        if i + 1 < n and name[i + 1] == "{":
            end = name.find("}", i + 2)
            if end < 0:
                parts.append(name[i:])
                break
            variable = name[i + 2 : end]
            end += 1
        else:
            end = i + 1
            while end < n and _is_word(name[end]):
                end += 1
            variable = name[i + 1 : end]
        value = environ.get(variable)
        parts.append(name[i:end] if value is None else value)
        i = end
    return "".join(parts)


def normpath(path: StrPath) -> str:
    """Normalize path, eliminating double slashes, etc."""
    name = fspath(path)
    if not name:
        return "."
    root = splitroot(name)[1]
    kept: list[str] = []
    for part in name.split("/"):
        if not part or part == ".":
            continue
        if part != ".." or (not root and not kept) or (kept and kept[-1] == ".."):
            kept.append(part)
        elif kept:
            kept.pop()
    whole = root + "/".join(kept)
    return whole if whole else "."


def abspath(path: StrPath) -> str:
    """Return an absolute path."""
    name = fspath(path)
    if not name.startswith("/"):
        name = join(getcwd(), name)
    return normpath(name)


def realpath(filename: StrPath, *, strict: bool = False) -> str:
    """Return the canonical path of the specified filename, eliminating any
    symbolic links encountered in the path."""
    name = fspath(filename)
    # the parts not resolved yet, the next one last; after a link's target, the link and "" (which no
    # part is): then the link is resolved, to where the path is
    rest = [part for part in reversed(name.split("/")) if part]
    path = "/" if name.startswith("/") else getcwd()
    resolved: dict[str, str] = {}
    pending: set[str] = set()
    while rest:
        part = rest.pop()
        if part == "":
            link = rest.pop()
            resolved[link] = path
            pending.discard(link)
            continue
        if part == ".":
            continue
        if part == "..":
            path = path[: max(1, path.rfind("/"))]
            continue
        newpath = path + part if path == "/" else path + "/" + part
        try:
            mode = lstat(newpath).st_mode & 0o170000
            if mode != 0o120000:
                if strict and mode != 0o040000 and any(p != "" for p in rest):
                    raise path_error(-ENOTDIR, newpath)
                path = newpath
                continue
            if newpath in resolved:
                path = resolved[newpath]
                continue
            if newpath in pending:
                # a loop of links
                if strict:
                    raise path_error(-ELOOP, newpath)
                path = newpath
                continue
            target = readlink(newpath)
        except OSError:
            if strict:
                raise
            path = newpath
            continue
        if target.startswith("/"):
            path = "/"
        pending.add(newpath)
        rest.append(newpath)
        rest.append("")
        rest.extend([p for p in reversed(target.split("/")) if p])
    return path


def relpath(path: StrPath, start: StrPath | None = None) -> str:
    """Return a relative version of a path"""
    name = fspath(path)
    if not name:
        raise ValueError("no path specified")
    begin = "." if start is None else fspath(start)
    start_parts = [x for x in abspath(begin).split("/") if x]
    path_parts = [x for x in abspath(name).split("/") if x]
    i = _common(start_parts, path_parts)
    parts = [".."] * (len(start_parts) - i) + path_parts[i:]
    return "/".join(parts) if parts else "."


def _common(a: list[str], b: list[str]) -> int:
    """How many parts two paths start with in common."""
    i = 0
    while i < len(a) and i < len(b) and a[i] == b[i]:
        i += 1
    return i


def commonpath(paths: list[str]) -> str:
    """Given a sequence of path names, returns the longest common sub-path."""
    if not paths:
        raise ValueError("commonpath() arg is an empty sequence")
    absolute = paths[0].startswith("/")
    for path in paths:
        if path.startswith("/") != absolute:
            raise ValueError("Can't mix absolute and relative paths")
    common = [c for c in paths[0].split("/") if c and c != "."]
    for path in paths[1:]:
        common = common[: _common(common, [c for c in path.split("/") if c and c != "."])]
    return ("/" if absolute else "") + "/".join(common)


# -- the files themselves (genericpath) ----------------------------------------------------


def exists(path: StrPath | int) -> bool:
    """Test whether a path exists.  Returns False for broken symbolic links"""
    try:
        stat(path)
    except (OSError, ValueError):
        return False
    return True


def lexists(path: StrPath) -> bool:
    """Test whether a path exists.  Returns True for broken symbolic links"""
    try:
        lstat(path)
    except (OSError, ValueError):
        return False
    return True


def isfile(path: StrPath | int) -> bool:
    """Test whether a path is a regular file"""
    try:
        st = stat(path)
    except (OSError, ValueError):
        return False
    return st.st_mode & 0o170000 == 0o100000


def isdir(s: StrPath | int) -> bool:
    """Return true if the pathname refers to an existing directory."""
    try:
        st = stat(s)
    except (OSError, ValueError):
        return False
    return st.st_mode & 0o170000 == 0o040000


def islink(path: StrPath) -> bool:
    """Test whether a path is a symbolic link"""
    try:
        st = lstat(path)
    except (OSError, ValueError):
        return False
    return st.st_mode & 0o170000 == 0o120000


def getsize(filename: StrPath | int) -> int:
    """Return the size of a file, reported by os.stat()."""
    return stat(filename).st_size


def getmtime(filename: StrPath | int) -> float:
    """Return the last modification time of a file, reported by os.stat()."""
    return stat(filename).st_mtime


def getatime(filename: StrPath | int) -> float:
    """Return the last access time of a file, reported by os.stat()."""
    return stat(filename).st_atime


def getctime(filename: StrPath | int) -> float:
    """Return the metadata change time of a file, reported by os.stat()."""
    return stat(filename).st_ctime


def samestat(s1: stat_result, s2: stat_result) -> bool:
    """Test whether two stat buffers reference the same file"""
    return s1.st_ino == s2.st_ino and s1.st_dev == s2.st_dev


def samefile(f1: StrPath | int, f2: StrPath | int) -> bool:
    """Test whether two pathnames reference the same actual file or directory

    This is determined by the device number and i-node number and
    raises an exception if an os.stat() call on either pathname fails.
    """
    return samestat(stat(f1), stat(f2))


def commonprefix(m: list[str]) -> str:
    """Given a list of pathnames, returns the longest common leading component"""
    if not m:
        return ""
    s1 = min(m)
    s2 = max(m)
    for i, c in enumerate(s1):
        if i >= len(s2) or c != s2[i]:
            return s1[:i]
    return s1
