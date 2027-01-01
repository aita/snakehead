# SPDX-License-Identifier: MIT AND PSF-2.0
"""The patterns of fnmatch, glob and pathlib, matched without a regular expression, and as one. No files: a
program under a host has fnmatch.

The behaviour is CPython 3.14's Lib/fnmatch.py and Lib/glob.py (fnmatch's _translate and what follows
from it). Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: a pattern is a list of pieces, not a regular expression.
"""

__all__ = ["SPECIAL", "Pattern", "Segment", "has_magic", "join_translated_parts", "match_from", "match_parts", "translate_part"]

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
        # a pattern of one * and nothing else special: what a name begins and ends with
        self._ends = sep == "" and pattern.count("*") == 1 and "?" not in pattern and "[" not in pattern
        before, _, after = pattern.partition("*")
        self._before = before
        self._after = after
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
        # the place of the pattern's one *: what comes after it is at the name's end
        self._star = -1
        if sep == "":
            for k in range(len(self._pieces)):
                if self._pieces[k].kind == STAR:
                    if self._star >= 0:
                        self._star = -1
                        break
                    self._star = k

    def matches(self, name: str) -> bool:
        if self._fold:
            name = name.lower()
        if self._ends:
            return len(name) >= len(self._before) + len(self._after) and name.startswith(self._before) and name.endswith(self._after)
        pieces = self._pieces
        n = len(name)
        m = len(pieces)
        one = self._star
        if one >= 0:
            if n < m - 1:
                return False
            for k in range(m - 1, one, -1):
                if not pieces[k].takes(name[n - m + k]):
                    return False
            for k in range(one):
                if not pieces[k].takes(name[k]):
                    return False
            return True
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


class Segment:
    """A pattern's part between two separators: ** (any number of the path's), * or a pattern."""

    def __init__(self, part: str, fold: bool, recursive: bool) -> None:
        self.many = recursive and part == "**"
        self.pattern = Pattern(part, fold)
        self.some = part == "*"   # one name, not an empty one


def match_from(names: list[str], i: int, parts: list[Segment], k: int) -> bool:
    while k < len(parts):
        part = parts[k]
        if part.many:
            if k == len(parts) - 1:
                return i < len(names)
            for j in range(i, len(names)):
                # (one or more names and their separators: not an absolute path's empty first name alone)
                if not (j == i + 1 and not names[i]) and match_from(names, j, parts, k + 1):
                    return True
            return False
        if i >= len(names) or (part.some and not names[i]) or not part.pattern.matches(names[i]):
            return False
        i += 1
        k += 1
    return i == len(names)


def match_parts(path: str, pattern: str, sep: str, fold: bool, recursive: bool) -> bool:
    """Whether the whole path matches, part by part."""
    return match_from(path.split(sep), 0, [Segment(p, fold, recursive) for p in pattern.split(sep)], 0)


# -- patterns as regular expressions (fnmatch.translate and glob.translate) -------------------

# what re.escape() writes a backslash before
SPECIAL = "()[]{}?*+-|^$\\.&~# \t\n\r\v\f"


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


def translate_part(pat: str, star: str, question_mark: str) -> tuple[list[str], list[int]]:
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
            res.append("\\" + c if c in SPECIAL else c)
    return res, star_indices


def join_translated_parts(parts: list[str], star_indices: list[int]) -> str:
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
