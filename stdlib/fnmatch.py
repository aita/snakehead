# SPDX-License-Identifier: MIT AND PSF-2.0
"""Filename matching with shell patterns.

fnmatch(FILENAME, PATTERN) matches according to the local convention.
fnmatchcase(FILENAME, PATTERN) always takes case in account.

The functions operate by translating the pattern into a regular
expression.  They cache the compiled regular expressions for speed.

The function translate(PATTERN) returns a regular expression
corresponding to PATTERN.  (It does not compile it.)

Snakehead: a pattern is matched by the module itself, with no regular expression and no cache;
translate() gives CPython's text. The names are strs (no bytes), and no case is normalized: a file
name is what the host says it is, as on POSIX.

Adapted from CPython 3.14's Lib/fnmatch.py (translate's functions, and their reading of a set).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; the matching by hand; strs alone.
"""

from collections.abc import Iterable

__all__ = ["filter", "filterfalse", "fnmatch", "fnmatchcase", "translate"]

_SPECIAL = "()[]{}?*+-|^$\\.&~# \t\n\r\v\f"


def fnmatch(name: str, pat: str) -> bool:
    """Test whether FILENAME matches PATTERN.

    Patterns are Unix shell style:

    *       matches everything
    ?       matches any single character
    [seq]   matches any character in seq
    [!seq]  matches any char not in seq

    An initial period in FILENAME is not special.
    Both FILENAME and PATTERN are first case-normalized
    if the operating system requires it.
    If you don't want this, use fnmatchcase(FILENAME, PATTERN).
    """
    return _Pattern(pat).match(name)


def filter(names: Iterable[str], pat: str) -> list[str]:
    """Construct a list from those elements of the iterable NAMES that match PAT."""
    pattern = _Pattern(pat)
    return [name for name in names if pattern.match(name)]


def filterfalse(names: Iterable[str], pat: str) -> list[str]:
    """Construct a list from those elements of the iterable NAMES that do not match PAT."""
    pattern = _Pattern(pat)
    return [name for name in names if not pattern.match(name)]


def fnmatchcase(name: str, pat: str) -> bool:
    """Test whether FILENAME matches PATTERN, including case.

    This is a version of fnmatch() which doesn't case-normalize
    its arguments.
    """
    return _Pattern(pat).match(name)


class _Piece:
    """What one place of a pattern matches: a character (kind "c"), any character ("?"), any
    characters ("*"), or one of a set ("["), of the characters of text and the ranges."""

    def __init__(self, kind: str, text: str, negated: bool, ranges: list[tuple[str, str]]) -> None:
        self.kind = kind
        self.text = text
        self.negated = negated
        self.ranges = ranges

    def takes(self, c: str) -> bool:
        if self.kind == "c":
            return c == self.text
        if self.kind == "?":
            return True
        found = c in self.text
        if not found:
            for lo, hi in self.ranges:
                if lo <= c <= hi:
                    found = True
                    break
        return found != self.negated


class _Pattern:
    def __init__(self, pat: str) -> None:
        self.pieces: list[_Piece] = []
        i = 0
        n = len(pat)
        while i < n:
            c = pat[i]
            i += 1
            if c == "*":
                if not self.pieces or self.pieces[-1].kind != "*":
                    self.pieces.append(_Piece("*", "", False, []))
            elif c == "?":
                self.pieces.append(_Piece("?", "", False, []))
            elif c == "[":
                j = _set_end(pat, i)
                if j >= n:
                    self.pieces.append(_Piece("c", "[", False, []))
                else:
                    self.pieces.append(_set_piece(_chunks(pat, i, j)))
                    i = j + 1
            else:
                self.pieces.append(_Piece("c", c, False, []))

    def match(self, name: str) -> bool:
        pieces = self.pieces
        m = len(pieces)
        n = len(name)
        i = 0
        p = 0
        # the last * met, and the characters it has taken so far
        star = -1
        taken = 0
        while i < n:
            if p < m and pieces[p].kind == "*":
                star = p
                taken = i
                p += 1
            elif p < m and pieces[p].takes(name[i]):
                i += 1
                p += 1
            elif star >= 0:
                taken += 1
                i = taken
                p = star + 1
            else:
                return False
        while p < m and pieces[p].kind == "*":
            p += 1
        return p == m


def _set_piece(chunks: list[str]) -> _Piece:
    negated = chunks[0].startswith("!")
    if negated:
        chunks[0] = chunks[0][1:]
    ranges = [(chunks[k - 1][-1], chunks[k][0]) for k in range(1, len(chunks))]
    return _Piece("[", "".join(chunks), negated, ranges)


def _set_end(pat: str, i: int) -> int:
    """The place of the ] that ends the set whose text starts at i, or pat's length."""
    n = len(pat)
    j = i
    if j < n and pat[j] == "!":
        j += 1
    if j < n and pat[j] == "]":
        j += 1
    while j < n and pat[j] != "]":
        j += 1
    return j


def _chunks(pat: str, i: int, j: int) -> list[str]:
    """The text of a set, pat[i:j], cut at the hyphens that make ranges: each range is from the
    last character of a chunk to the first of the next."""
    if "-" not in pat[i:j]:
        return [pat[i:j]]
    chunks: list[str] = []
    k = i + 2 if pat[i] == "!" else i + 1
    while True:
        k = pat.find("-", k, j)
        if k < 0:
            break
        chunks.append(pat[i:k])
        i = k + 1
        k = k + 3
    chunk = pat[i:j]
    if chunk:
        chunks.append(chunk)
    else:
        chunks[-1] += "-"
    # Remove empty ranges -- invalid in RE.
    for k in range(len(chunks) - 1, 0, -1):
        if chunks[k - 1][-1] > chunks[k][0]:
            chunks[k - 1] = chunks[k - 1][:-1] + chunks[k][1:]
            del chunks[k]
    return chunks


def translate(pat: str) -> str:
    """Translate a shell PATTERN to a regular expression.

    There is no way to quote meta-characters.
    """

    parts, star_indices = _translate(pat, "*", ".")
    return _join_translated_parts(parts, star_indices)


def _translate(pat: str, star: str, question_mark: str) -> tuple[list[str], list[int]]:
    res: list[str] = []
    star_indices: list[int] = []

    i = 0
    n = len(pat)
    while i < n:
        c = pat[i]
        i = i + 1
        if c == "*":
            # store the position of the wildcard
            star_indices.append(len(res))
            res.append(star)
            # compress consecutive `*` into one
            while i < n and pat[i] == "*":
                i += 1
        elif c == "?":
            res.append(question_mark)
        elif c == "[":
            j = _set_end(pat, i)
            if j >= n:
                res.append("\\[")
            else:
                chunks = _chunks(pat, i, j)
                if len(chunks) == 1 and "-" not in pat[i:j]:
                    stuff = chunks[0].replace("\\", "\\\\")
                else:
                    # Escape backslashes and hyphens for set difference (--).
                    # Hyphens that create ranges shouldn't be escaped.
                    stuff = "-".join([s.replace("\\", "\\\\").replace("-", "\\-") for s in chunks])
                i = j + 1
                if not stuff:
                    # Empty range: never match.
                    res.append("(?!)")
                elif stuff == "!":
                    # Negated empty range: match any character.
                    res.append(".")
                else:
                    # Escape set operations (&&, ~~ and ||).
                    stuff = "".join(["\\" + s if s in "&~|" else s for s in stuff])
                    if stuff[0] == "!":
                        stuff = "^" + stuff[1:]
                    elif stuff[0] == "^" or stuff[0] == "[":
                        stuff = "\\" + stuff
                    res.append(f"[{stuff}]")
        else:
            res.append("\\" + c if c in _SPECIAL else c)
    return res, star_indices


def _join_translated_parts(parts: list[str], star_indices: list[int]) -> str:
    if not star_indices:
        return "(?s:" + "".join(parts) + ")\\z"
    j = star_indices[0]
    buffer = parts[:j]   # fixed pieces at the start
    i = j + 1
    for j in star_indices[1:]:
        # Now deal with STAR fixed STAR fixed ...
        # For an interior `STAR fixed` pairing, we want to do a minimal
        # .*? match followed by `fixed`, with no possibility of backtracking.
        # Atomic groups ("(?>...)") allow us to spell that directly.
        # Note: people rely on the undocumented ability to join multiple
        # translate() results together via "|" to build large regexps matching
        # "one of many" shell patterns.
        buffer.append("(?>.*?")
        buffer.extend(parts[i:j])
        buffer.append(")")
        i = j + 1
    buffer.append(".*")
    buffer.extend(parts[i:])
    return "(?s:" + "".join(buffer) + ")\\z"
