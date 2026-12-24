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

from snakehead_pattern import Pattern, Segment, has_magic, match_from

__all__ = ["Globber"]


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
        segments = [Segment(p, self.fold, True) for p in joined.split(self.sep)]
        start = len(path)
        if every or match_from([""], 0, segments, 0):
            yield from self.select(path, parts, at, exists)
        stack = [path]
        while stack:
            for entry in _entries(stack.pop()):
                is_dir = entry.is_dir(follow_symlinks=self.follow_symlinks)
                if not is_dir and dir_only:
                    continue
                found = entry.path
                below = found + self.sep if dir_only else found
                if every or match_from(found[start:].split(self.sep), 0, segments, 0):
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
