# SPDX-License-Identifier: MIT AND PSF-2.0
"""ntpath: os.path on Windows. On other systems, the functions of paths alone, as CPython's.

The code and the docstrings are CPython 3.14's Lib/ntpath.py and Lib/genericpath.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations;
strs alone; expandvars() read by hand; normcase() lowers with str.lower(); realpath() asks the system
for the final path, and gives the absolute one where there is none; no isdevdrive.
"""

from collections.abc import Iterable
from errno import ENOENT

from snakehead_files import StrPath, decode_name, encode_path, fspath, path_error, taken
from snakehead_osbase import ALLOW_MISSING as ALLOW_MISSING
from snakehead_osbase import AllowMissing, environ, getcwd
from snakehead_osbase import isjunction as isjunction
from snakehead_osbase import lstat, on_windows, stat, stat_result
from snakehead_system import lib

__all__ = ["ALLOW_MISSING", "abspath", "altsep", "basename", "commonpath", "commonprefix", "curdir", "defpath", "devnull",
           "dirname", "exists", "expanduser", "expandvars", "extsep", "getatime", "getctime", "getmtime", "getsize", "isabs",
           "isdir", "isfile", "isjunction", "islink", "ismount", "isreserved", "join", "lexists", "normcase", "normpath", "pardir",
           "pathsep", "realpath", "relpath", "samefile", "sameopenfile", "samestat", "sep", "split", "splitdrive",
           "splitext", "splitroot"]

curdir = "."
pardir = ".."
extsep = "."
sep = "\\"
pathsep = ";"
defpath = ".;C:\\bin"
altsep: str | None = "/"
devnull = "nul"


def normcase(s: StrPath) -> str:
    """Normalize case of pathname.

    Makes all characters lowercase and all slashes into backslashes."""
    return fspath(s).replace("/", "\\").lower()


def isabs(s: StrPath) -> bool:
    """Test whether a path is absolute"""
    name = fspath(s)[:3].replace("/", "\\")
    # Absolute: UNC, device, and paths with a drive and root.
    return name[1:3] == ":\\" or name.startswith("\\\\")


def join(path: StrPath, *paths: StrPath) -> str:
    """Join two (or more) paths."""
    drive, root, tail = splitroot(path)
    for p in paths:
        p_drive, p_root, p_tail = splitroot(p)
        if p_root:
            # Second path is absolute
            if p_drive or not drive:
                drive = p_drive
            root = p_root
            tail = p_tail
            continue
        if p_drive and p_drive != drive:
            if p_drive.lower() != drive.lower():
                # Different drives => ignore the first path entirely
                drive = p_drive
                root = p_root
                tail = p_tail
                continue
            # Same drive in different case
            drive = p_drive
        # Second path is relative to the first
        if tail and tail[-1] not in "\\/":
            tail += "\\"
        tail += p_tail
    # add separator between UNC and non-absolute path
    if tail and not root and drive and drive[-1] not in ":\\/":
        return drive + "\\" + tail
    return drive + root + tail


def splitdrive(p: StrPath) -> tuple[str, str]:
    """Split a pathname into drive/UNC sharepoint and relative path specifiers.
    Returns a 2-tuple (drive_or_unc, path); either part may be empty."""
    drive, root, tail = splitroot(p)
    return drive, root + tail


def splitroot(p: StrPath) -> tuple[str, str, str]:
    """Split a pathname into drive, root and tail.

    The tail contains anything after the root."""
    name = fspath(p)
    norm = name.replace("/", "\\")
    if norm.startswith("\\"):
        if norm.startswith("\\\\"):
            # UNC drives, e.g. \\server\share or \\?\UNC\server\share
            # Device drives, e.g. \\.\device or \\?\device
            start = 8 if norm[:8].upper() == "\\\\?\\UNC\\" else 2
            index = norm.find("\\", start)
            if index == -1:
                return name, "", ""
            index2 = norm.find("\\", index + 1)
            if index2 == -1:
                return name, "", ""
            return name[:index2], name[index2 : index2 + 1], name[index2 + 1 :]
        # Relative path with root, e.g. \Windows
        return "", name[:1], name[1:]
    if norm[1:2] == ":":
        if norm[2:3] == "\\":
            # Absolute drive-letter path, e.g. X:\Windows
            return name[:2], name[2:3], name[3:]
        # Relative path with drive, e.g. X:Windows
        return name[:2], "", name[2:]
    # Relative path, e.g. Windows
    return "", "", name


def split(p: StrPath) -> tuple[str, str]:
    """Split a pathname.

    Return tuple (head, tail) where tail is everything after the final slash.
    Either part may be empty."""
    drive, root, tail = splitroot(p)
    # set i to index beyond p's last slash
    i = len(tail)
    while i > 0 and tail[i - 1] not in "\\/":
        i -= 1
    return drive + root + tail[:i].rstrip("\\/"), tail[i:]


def splitext(p: StrPath) -> tuple[str, str]:
    """Split the extension from a pathname.

    Extension is everything from the last dot to the end, ignoring
    leading dots.  Returns "(root, ext)"; ext may be empty."""
    name = fspath(p)
    start = max(name.rfind("/"), name.rfind("\\")) + 1
    dot = name.rfind(".")
    if dot >= start:
        # skip all leading dots
        i = start
        while i < dot:
            if name[i] != ".":
                return name[:dot], name[dot:]
            i += 1
    return name, ""


def basename(p: StrPath) -> str:
    """Returns the final component of a pathname"""
    return split(p)[1]


def dirname(p: StrPath) -> str:
    """Returns the directory component of a pathname"""
    return split(p)[0]


def ismount(path: StrPath) -> bool:
    """Test whether a path is a mount point (a drive root, the root of a
    share, or a mounted volume)"""
    drive, root, rest = splitroot(abspath(path))
    if drive and drive[0] in "\\/":
        return not rest
    return root != "" and not rest


_reserved_names = frozenset(["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
                            + [f"COM{c}" for c in "123456789\xb9\xb2\xb3"] + [f"LPT{c}" for c in "123456789\xb9\xb2\xb3"])


def isreserved(path: StrPath) -> bool:
    """Return true if the pathname is reserved by the system."""
    # Refer to "Naming Files, Paths, and Namespaces":
    # https://docs.microsoft.com/en-us/windows/win32/fileio/naming-a-file
    return any(_isreservedname(name) for name in splitroot(path)[2].replace("/", "\\").split("\\"))


def _isreservedname(name: str) -> bool:
    """Return true if the filename is reserved by the system."""
    # Trailing dots and spaces are reserved.
    if name.endswith((".", " ")):
        return name not in (".", "..")
    # Wildcards, separators, colon, and pipe (*?"<>/\\:|) are reserved.
    # ASCII control characters (0-31) are reserved.
    # Colon is reserved for file streams (e.g. "name:stream[:type]").
    for c in name:
        if c < " " or c in '"*:<>?|/\\':
            return True
    # DOS device names are reserved (e.g. "nul" or "nul .txt"). The rules
    # are complex and vary across Windows versions. On the side of
    # caution, return True for names that may not be reserved.
    return name.partition(".")[0].rstrip(" ").upper() in _reserved_names


def _profile() -> str:
    """The user's directory, or "" where the environment does not say."""
    profile = environ.get("USERPROFILE")
    if profile is not None:
        return profile
    home = environ.get("HOMEPATH")
    if home is None:
        return ""
    drive = environ.get("HOMEDRIVE")
    return join("" if drive is None else drive, home)


def expanduser(path: StrPath) -> str:
    """Expand ~ and ~user constructs.

    If user or $HOME is unknown, do nothing."""
    name = fspath(path)
    if not name.startswith("~"):
        return name
    i = 1
    while i < len(name) and name[i] not in "\\/":
        i += 1
    profile = _profile()
    if not profile:
        return name
    if i != 1:
        user = name[1:i]
        current = environ.get("USERNAME")
        if user != current:
            # Try to guess user home directory.  By default all user
            # profile directories are located in the same place and are
            # named by corresponding usernames.
            if current is None or current != basename(profile):
                return name
            profile = join(dirname(profile), user)
    return profile + name[i:]


def _is_word(c: str) -> bool:
    return c.isascii() and (c.isalnum() or c in "_-")


def expandvars(path: StrPath) -> str:
    """Expand shell variables of the forms $var, ${var} and %var%.

    Unknown variables are left unchanged."""
    name = fspath(path)
    if "$" not in name and "%" not in name:
        return name
    parts: list[str] = []
    i = 0
    n = len(name)
    while i < n:
        c = name[i]
        end = i + 1
        variable = ""
        if c == "'":   # no expansion within single quotes
            close = name.find("'", i + 1)
            end = n if close < 0 else close + 1
        elif c == "%":   # variable or '%'
            if name[i + 1 : i + 2] == "%":
                parts.append(c)
                i += 2
                continue
            close = name.find("%", i + 1)
            if close < 0:
                parts.append(name[i:])
                break
            variable = name[i + 1 : close]
            end = close + 1
        elif c == "$":   # variable or '$$'
            if name[i + 1 : i + 2] == "$":
                parts.append(c)
                i += 2
                continue
            if name[i + 1 : i + 2] == "{":
                close = name.find("}", i + 2)
                if close < 0:
                    parts.append(name[i:])
                    break
                variable = name[i + 2 : close]
                end = close + 1
            else:
                while end < n and _is_word(name[end]):
                    end += 1
                variable = name[i + 1 : end]
        value = environ.get(variable) if variable else None
        parts.append(name[i:end] if value is None else value)
        i = end
    return "".join(parts)


def normpath(path: StrPath) -> str:
    """Normalize path, eliminating double slashes, etc."""
    drive, root, tail = splitroot(fspath(path).replace("/", "\\"))
    prefix = drive + root
    kept: list[str] = []
    for part in tail.split("\\"):
        if not part or part == ".":
            continue
        if part == "..":
            if kept and kept[-1] != "..":
                kept.pop()
                continue
            if root:
                continue
        kept.append(part)
    # If the path is now empty, substitute '.'
    if not prefix and not kept:
        kept.append(".")
    return prefix + "\\".join(kept)


def abspath(path: StrPath) -> str:
    """Return the absolute version of a path."""
    name = fspath(path)
    if not isabs(name):
        name = join(getcwd(), name)
    return normpath(name)


def realpath(path: StrPath, *, strict: bool | AllowMissing = False) -> str:
    """Return the canonical path of the specified filename, eliminating any
    symbolic links encountered in the path."""
    whole = abspath(path)
    if not on_windows:
        return whole
    if normcase(path) == "nul":
        return "\\\\.\\NUL"
    missing = isinstance(strict, AllowMissing)
    strictly = strict if isinstance(strict, bool) else True
    if "\0" in whole:
        if strictly:
            raise OSError("embedded null character in path")
        return whole
    n = lib.sys_final_path(encode_path(whole))
    if n >= 0:
        return decode_name(taken(n))
    if strictly:
        e = path_error(n, whole)
        if not (missing and e.errno == ENOENT):
            raise e
    # the part that exists, resolved, and the rest as it is
    head, tail = split(whole)
    if not tail:
        return whole
    return join(realpath(head, strict=strict), tail)


def relpath(path: StrPath, start: StrPath | None = None) -> str:
    """Return a relative version of a path"""
    name = fspath(path)
    if not name:
        raise ValueError("no path specified")
    begin = "." if start is None else fspath(start)
    start_drive, start_root, start_tail = splitroot(abspath(begin))
    path_drive, path_root, path_tail = splitroot(abspath(name))
    if normcase(start_drive) != normcase(path_drive):
        raise ValueError(f"path is on mount {path_drive!r}, start on mount {start_drive!r}")
    start_parts = start_tail.split("\\") if start_tail else []
    path_parts = path_tail.split("\\") if path_tail else []
    # Work out how much of the filepath is shared by start and path.
    i = 0
    while i < len(start_parts) and i < len(path_parts) and normcase(start_parts[i]) == normcase(path_parts[i]):
        i += 1
    parts = [".."] * (len(start_parts) - i) + path_parts[i:]
    return "\\".join(parts) if parts else "."


def commonpath(paths: Iterable[str]) -> str:
    """Given an iterable of path names, returns the longest common sub-path."""
    names = list(paths)
    if not names:
        raise ValueError("commonpath() arg is an empty iterable")
    drive, root, tail = splitroot(names[0].replace("/", "\\"))
    common = [c for c in tail.split("\\") if c and c != "."]
    for path in names[1:]:
        d, r, t = splitroot(path.replace("/", "\\"))
        if d.lower() != drive.lower():
            raise ValueError("Paths don't have the same drive")
        if r != root:
            if drive:
                raise ValueError("Can't mix absolute and relative paths")
            raise ValueError("Can't mix rooted and not-rooted paths")
        parts = [c for c in t.split("\\") if c and c != "."]
        i = 0
        while i < len(common) and i < len(parts) and common[i].lower() == parts[i].lower():
            i += 1
        common = common[:i]
    return drive + root + "\\".join(common)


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


def sameopenfile(fp1: int, fp2: int) -> bool:
    """Test whether two open file objects reference the same file"""
    return samestat(stat(fp1), stat(fp2))


def samefile(f1: StrPath | int, f2: StrPath | int) -> bool:
    """Test whether two pathnames reference the same actual file or directory

    This is determined by the device number and i-node number and
    raises an exception if an os.stat() call on either pathname fails.
    """
    return samestat(stat(f1), stat(f2))


def commonprefix(m: Iterable[str]) -> str:
    """Given a list of pathnames, returns the longest common leading component"""
    names = list(m)
    if not names:
        return ""
    s1 = min(names)
    s2 = max(names)
    for i, c in enumerate(s1):
        if i >= len(s2) or c != s2[i]:
            return s1[:i]
    return s1
