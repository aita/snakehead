# SPDX-License-Identifier: MIT AND PSF-2.0
"""What fnmatch, glob and pathlib share: a shell pattern matched without a regular expression, and
the walk of a pattern's parts.

The meaning of a pattern and the order of the results are CPython 3.14's Lib/fnmatch.py and
Lib/glob.py (_translate and _GlobberBase). Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: a pattern is a list of pieces, not a regular expression; the selectors are one generator.
"""

import os
from collections.abc import Iterator

__all__ = ["Globber", "Pattern", "has_magic", "match_parts"]

ANY = 0       # ?
STAR = 1      # *
LITERAL = 2   # a character
SET = 3       # [seq]
NOT = 4       # [!seq]
NEVER = 5     # [seq] with nothing in it, as [b-a]


class Piece:
    """One part of a pattern: kind, and the characters or the ranges (pairs of them) it matches."""

    def __init__(self, kind: int, chars: str, ranges: list[tuple[str, str]]) -> None:
        self.kind = kind
        self.chars = chars
        self.ranges = ranges

    def takes(self, c: str) -> bool:
        kind = self.kind
        if kind == LITERAL:
            return c == self.chars
        if kind == ANY:
            return True
        if kind == NEVER:
            return False
        found = c in self.chars
        if not found:
            for low, high in self.ranges:
                if low <= c <= high:
                    found = True
                    break
        return found == (kind == SET)


def _set(stuff: str) -> Piece:
    """The piece of [stuff]."""
    negated = stuff[:1] == "!"
    if negated:
        stuff = stuff[1:]
    chars = ""
    ranges: list[tuple[str, str]] = []
    if "-" not in stuff:
        chars = stuff
    else:
        # a hyphen first (after the !) or last is itself; one after a range starts the next chunk
        chunks: list[str] = []
        i = 0
        n = len(stuff)
        k = stuff.find("-", 1, n)
        while k >= 0:
            chunks.append(stuff[i:k])
            i = k + 1
            k = stuff.find("-", k + 3, n)
        if i < n:
            chunks.append(stuff[i:])
        else:
            chunks[-1] += "-"
        # empty ranges, as in b-a, are left out
        for k in range(len(chunks) - 1, 0, -1):
            if chunks[k - 1][-1] > chunks[k][0]:
                chunks[k - 1] = chunks[k - 1][:-1] + chunks[k][1:]
                del chunks[k]
        for k in range(len(chunks)):
            chunk = chunks[k]
            start = 1 if k > 0 else 0
            end = len(chunk) - 1 if k < len(chunks) - 1 else len(chunk)
            if start < end:
                chars += chunk[start:end]
            if k > 0:
                ranges.append((chunks[k - 1][-1], chunk[0]))
    if not chars and not ranges:
        return Piece(ANY if negated else NEVER, "", ranges)
    return Piece(NOT if negated else SET, chars, ranges)


class Pattern:
    """A shell pattern, to match whole names with."""

    def __init__(self, pattern: str, fold: bool, sep: str = "") -> None:
        self._sep = sep     # a character * and ? do not match
        self._fold = fold   # without regard to case
        self._pieces: list[Piece] = []
        if fold:
            pattern = pattern.lower()
        none: list[tuple[str, str]] = []
        i = 0
        n = len(pattern)
        while i < n:
            c = pattern[i]
            i += 1
            if c == "*":
                while i < n and pattern[i] == "*":
                    i += 1
                self._pieces.append(Piece(STAR, "", none))
            elif c == "?":
                self._pieces.append(Piece(ANY, "", none))
            elif c == "[":
                j = i
                if j < n and pattern[j] == "!":
                    j += 1
                if j < n and pattern[j] == "]":
                    j += 1
                while j < n and pattern[j] != "]":
                    j += 1
                if j >= n:
                    self._pieces.append(Piece(LITERAL, "[", none))
                else:
                    self._pieces.append(_set(pattern[i:j]))
                    i = j + 1
            else:
                self._pieces.append(Piece(LITERAL, c, none))

    def matches(self, name: str) -> bool:
        if self._fold:
            name = name.lower()
        pieces = self._pieces
        n = len(name)
        m = len(pieces)
        i = 0
        k = 0
        star = -1     # the last * met, and where in name what follows it is tried
        tried = 0
        while i < n:
            if k < m and pieces[k].kind == STAR:
                star = k
                tried = i
                k += 1
            elif k < m and pieces[k].takes(name[i]) and not (pieces[k].kind == ANY and name[i] == self._sep):
                i += 1
                k += 1
            elif star >= 0 and name[tried] != self._sep:
                tried += 1
                i = tried
                k = star + 1
            else:
                return False
        while k < m and pieces[k].kind == STAR:
            k += 1
        return k == m


def has_magic(s: str) -> bool:
    return "*" in s or "?" in s or "[" in s


class _Segment:
    """A pattern's part between two separators: ** (any number of the path's), * or a pattern."""

    def __init__(self, part: str, fold: bool, recursive: bool) -> None:
        self.many = recursive and part == "**"
        self.pattern = Pattern(part, fold)
        self.some = part == "*"   # one name, not an empty one


def _match_from(names: list[str], i: int, parts: list[_Segment], k: int) -> bool:
    while k < len(parts):
        part = parts[k]
        if part.many:
            if k == len(parts) - 1:
                return i < len(names)
            for j in range(i, len(names)):
                # (one or more names and their separators: not an absolute path's empty first name alone)
                if not (j == i + 1 and not names[i]) and _match_from(names, j, parts, k + 1):
                    return True
            return False
        if i >= len(names) or (part.some and not names[i]) or not part.pattern.matches(names[i]):
            return False
        i += 1
        k += 1
    return i == len(names)


def match_parts(path: str, pattern: str, sep: str, fold: bool, recursive: bool) -> bool:
    """Whether the whole path matches, part by part."""
    return _match_from(path.split(sep), 0, [_Segment(p, fold, recursive) for p in pattern.split(sep)], 0)


class Globber:
    """The paths under one that a pattern's parts give, as pathlib's glob() yields them."""

    def __init__(self, sep: str, fold: bool, pedantic: bool, follow_symlinks: bool) -> None:
        self.sep = sep
        self.fold = fold
        self.pedantic = pedantic          # look for a part without magic among the names too
        self.follow_symlinks = follow_symlinks

    def select(self, path: str, parts: list[str], at: int, exists: bool) -> Iterator[str]:
        """What parts[at:] select from path, which ends with a separator unless no part is left."""
        n = len(parts)
        if at == n:
            if exists or os.path.lexists(path):
                yield path
            return
        part = parts[at]
        at += 1
        if part == "**":
            while at < n and parts[at] == "**":
                at += 1
            joined = "**"
            if self.follow_symlinks:
                while at < n and not _special(parts[at]):
                    joined += self.sep + parts[at]
                    at += 1
            yield from self._recursive(path, joined, parts, at, exists)
        elif _special(part):
            yield from self.select(path + part + (self.sep if at < n else ""), parts, at, exists)
        elif not self.pedantic and not has_magic(part):
            while at < n and not has_magic(parts[at]):
                part += self.sep + parts[at]
                at += 1
            yield from self.select(path + part + (self.sep if at < n else ""), parts, at, False)
        else:
            yield from self._children(path, part, parts, at)

    def _children(self, path: str, part: str, parts: list[str], at: int) -> Iterator[str]:
        every = part == "*"
        pattern = Pattern(part, self.fold)
        for entry in _entries(path):
            if every or pattern.matches(entry.name):
                if at == len(parts):
                    yield entry.path
                elif entry.is_dir():
                    yield from self.select(entry.path + self.sep, parts, at, True)

    def _recursive(self, path: str, joined: str, parts: list[str], at: int, exists: bool) -> Iterator[str]:
        every = joined == "**"
        dir_only = at < len(parts)
        segments = [_Segment(p, self.fold, True) for p in joined.split(self.sep)]
        start = len(path)
        if every or _match_from([""], 0, segments, 0):
            yield from self.select(path, parts, at, exists)
        stack = [path]
        while stack:
            for entry in _entries(stack.pop()):
                is_dir = entry.is_dir(follow_symlinks=self.follow_symlinks)
                if not is_dir and dir_only:
                    continue
                found = entry.path
                below = found + self.sep if dir_only else found
                if every or _match_from(found[start:].split(self.sep), 0, segments, 0):
                    if dir_only:
                        yield from self.select(below, parts, at, True)
                    else:
                        yield below
                if is_dir:
                    stack.append(below)


def _special(part: str) -> bool:
    return part in ("", ".", "..")


def _entries(path: str) -> list[os.DirEntry[str]]:
    try:
        return list(os.scandir(path))
    except OSError:
        return []
