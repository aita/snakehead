# SPDX-License-Identifier: MIT AND PSF-2.0
r"""Support for regular expressions (RE).

This module provides regular expression matching operations similar to
those found in Perl.  It supports both 8-bit and Unicode strings; both
the pattern and the strings being processed can contain null bytes and
characters outside the US ASCII range.

Regular expressions can contain both special and ordinary characters.
Most ordinary characters, like "A", "a", or "0", are the simplest
regular expressions; they simply match themselves.  You can
concatenate ordinary characters, so last matches the string 'last'.

The special characters are:
    "."      Matches any character except a newline.
    "^"      Matches the start of the string.
    "$"      Matches the end of the string or just before the newline at
             the end of the string.
    "*"      Matches 0 or more (greedy) repetitions of the preceding RE.
             Greedy means that it will match as many repetitions as possible.
    "+"      Matches 1 or more (greedy) repetitions of the preceding RE.
    "?"      Matches 0 or 1 (greedy) of the preceding RE.
    *?,+?,?? Non-greedy versions of the previous three special characters.
    {m,n}    Matches from m to n repetitions of the preceding RE.
    {m,n}?   Non-greedy version of the above.
    "\\"     Either escapes special characters or signals a special sequence.
    []       Indicates a set of characters.
             A "^" as the first character indicates a complementing set.
    "|"      A|B, creates an RE that will match either A or B.
    (...)    Matches the RE inside the parentheses.
             The contents can be retrieved or matched later in the string.
    (?aiLmsux) The letters set the corresponding flags defined below.
    (?:...)  Non-grouping version of regular parentheses.
    (?P<name>...) The substring matched by the group is accessible by name.
    (?P=name)     Matches the text matched earlier by the group named name.
    (?#...)  A comment; ignored.
    (?=...)  Matches if ... matches next, but doesn't consume the string.
    (?!...)  Matches if ... doesn't match next.
    (?<=...) Matches if preceded by ... (must be fixed length).
    (?<!...) Matches if not preceded by ... (must be fixed length).
    (?(id/name)yes|no) Matches yes pattern if the group with id/name matched,
                       the (optional) no pattern otherwise.

The special sequences consist of "\\" and a character from the list
below.  If the ordinary character is not on the list, then the
resulting RE will match the second character.
    \number  Matches the contents of the group of the same number.
    \A       Matches only at the start of the string.
    \z       Matches only at the end of the string.
    \b       Matches the empty string, but only at the start or end of a word.
    \B       Matches the empty string, but not at the start or end of a word.
    \d       Matches any decimal digit; equivalent to the set [0-9] in
             bytes patterns or string patterns with the ASCII flag.
             In string patterns without the ASCII flag, it will match the whole
             range of Unicode digits.
    \D       Matches any non-digit character; equivalent to [^\d].
    \s       Matches any whitespace character; equivalent to [ \t\n\r\f\v] in
             bytes patterns or string patterns with the ASCII flag.
             In string patterns without the ASCII flag, it will match the whole
             range of Unicode whitespace characters.
    \S       Matches any non-whitespace character; equivalent to [^\s].
    \w       Matches any alphanumeric character; equivalent to [a-zA-Z0-9_]
             in bytes patterns or string patterns with the ASCII flag.
             In string patterns without the ASCII flag, it will match the
             range of Unicode alphanumeric characters (letters plus digits
             plus underscore).
    \W       Matches the complement of \w.
    \\       Matches a literal backslash.

This module exports the following functions:
    match     Match a regular expression pattern to the beginning of a string.
    fullmatch Match a regular expression pattern to all of a string.
    search    Search a string for the presence of a pattern.
    sub       Substitute occurrences of a pattern found in a string.
    subn      Same as sub, but also return the number of substitutions made.
    split     Split a string by the occurrences of a pattern.
    findall   Find all occurrences of a pattern in a string.
    finditer  Return an iterator yielding a Match object for each match.
    compile   Compile a pattern into a Pattern object.
    purge     Clear the regular expression cache.
    escape    Backslash all non-alphanumerics in a string.

Each function other than purge and escape can take an optional 'flags' argument
consisting of one or more of the following module constants, joined by "|".
A, L, and U are mutually exclusive.
    A  ASCII       For string patterns, make \w, \W, \b, \B, \d, \D
                   match the corresponding ASCII character categories
                   (rather than the whole Unicode categories, which is the
                   default).
                   For bytes patterns, this flag is the only available
                   behaviour and needn't be specified.
    I  IGNORECASE  Perform case-insensitive matching.
    L  LOCALE      Make \w, \W, \b, \B, dependent on the current locale.
    M  MULTILINE   "^" matches the beginning of lines (after a newline)
                   as well as the string.
                   "$" matches the end of lines (before a newline) as well
                   as the end of the string.
    S  DOTALL      "." matches any character at all, including the newline.
    X  VERBOSE     Ignore whitespace and comments for nicer looking RE's.
    U  UNICODE     For compatibility only. Ignored for string patterns (it
                   is the default), and forbidden for bytes patterns.

This module also defines exception 'PatternError', aliased to 'error' for
backward compatibility.

Snakehead: a program's locale is C's. \N{...} in a pattern is not supported yet. There are no
FutureWarnings and no DeprecationWarnings (count and maxsplit by position).

Adapted from CPython 3.14's Lib/re/__init__.py and Modules/_sre/sre.c (Pattern, Match, their
methods' docstrings). Copyright (c) 1998-2001 by Secret Labs AB. All rights reserved.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Of the
SRE library CPython says: This version of the SRE library can be redistributed under CNRI's
Python 1.6 license. For any other use, please contact Secret Labs AB (info@pythonware.com).
Portions of this engine have been developed in cooperation with CNRI. Hewlett-Packard provided
funding for 1.6 integration and other work.
Changes: type annotations; Pattern and Match written in Snakehead, generic over str and bytes; one
cache for each of the two; no Scanner, no pickling.
"""

import sys
from collections.abc import Iterator
from enum import IntFlag
from typing import Any, Callable, Final

from snakehead.types import i64

from ._compiler import dis, make_code
from ._constants import PatternError, SRE_FLAG_DEBUG
from ._constants import PatternError as error   # (the name before 3.13)
from ._engine import (Program, State, bytes_start, index_of_offset, offset_of_index, part_of, str_size,
                      str_start, text_of_bytes, text_of_str)
from ._parser import parse, parse_template

# public symbols
__all__ = [
    "match", "fullmatch", "search", "sub", "subn", "split",
    "findall", "finditer", "compile", "purge", "escape",
    "error", "Pattern", "Match", "A", "I", "L", "M", "S", "X", "U",
    "ASCII", "IGNORECASE", "LOCALE", "MULTILINE", "DOTALL", "VERBOSE",
    "UNICODE", "NOFLAG", "RegexFlag", "PatternError",
    "DEBUG",   # (not in CPython's list: here a name that is not in it cannot be read as re.DEBUG)
]


class RegexFlag(IntFlag):
    NOFLAG = 0
    ASCII = 256   # assume ascii "locale"
    A = 256
    IGNORECASE = 2   # ignore case
    I = 2
    LOCALE = 4   # assume current 8-bit locale
    L = 4
    UNICODE = 32   # assume unicode "locale"
    U = 32
    MULTILINE = 8   # make anchors look for newline
    M = 8
    DOTALL = 16   # make dot match newline
    S = 16
    VERBOSE = 64   # ignore whitespace and comments
    X = 64
    # sre extensions (experimental, don't rely on these)
    DEBUG = 128   # dump pattern after compilation

    def __repr__(self) -> str:
        return _flags_text(self.value) if self.value != 0 else "re.NOFLAG"

    def __str__(self) -> str:
        return repr(self)


NOFLAG: Final = RegexFlag.NOFLAG
ASCII: Final = RegexFlag.ASCII
A: Final = RegexFlag.ASCII
IGNORECASE: Final = RegexFlag.IGNORECASE
I: Final = RegexFlag.IGNORECASE
LOCALE: Final = RegexFlag.LOCALE
L: Final = RegexFlag.LOCALE
UNICODE: Final = RegexFlag.UNICODE
U: Final = RegexFlag.UNICODE
MULTILINE: Final = RegexFlag.MULTILINE
M: Final = RegexFlag.MULTILINE
DOTALL: Final = RegexFlag.DOTALL
S: Final = RegexFlag.DOTALL
VERBOSE: Final = RegexFlag.VERBOSE
X: Final = RegexFlag.VERBOSE
DEBUG: Final = RegexFlag.DEBUG

_FAR: Final = 4611686018427387903   # past any text, and an int without an object of its own


def _flags_text(flags: int) -> str:
    names: list[str] = []
    for value, name in ((2, "re.IGNORECASE"), (4, "re.LOCALE"), (8, "re.MULTILINE"), (16, "re.DOTALL"),
                        (32, "re.UNICODE"), (64, "re.VERBOSE"), (128, "re.DEBUG"), (256, "re.ASCII")):
        if flags & value != 0:
            names.append(name)
            flags &= ~value
    if flags != 0:
        names.append(hex(flags))
    return "|".join(names)


class _Template[AnyStr: (str, bytes)]:
    """A replacement string parsed: literals[0], the group groups[0], literals[1]..."""

    def __init__(self, literals: list[AnyStr], groups: list[int]) -> None:
        self.literals: list[AnyStr] = literals
        self.groups: list[int] = groups


class Match[AnyStr: (str, bytes)]:
    """The result of re.match() and re.search().
    Match objects always have a boolean value of True."""

    def __init__(self, re: "Pattern[AnyStr]", string: AnyStr, pos: int, endpos: int, st: State) -> None:
        self.re: Pattern[AnyStr] = re   # The regular expression object.
        self.string: AnyStr = string   # The string passed to match() or search().
        self.pos: int = pos   # The index into the string at which the RE engine started looking for a match.
        self.endpos: int = endpos   # The index into the string beyond which the RE engine will not go.
        # The integer index of the last matched capturing group.
        self.lastindex: int | None = int(st.lastindex) if st.lastindex >= 0 else None
        # places in the text: bytes from its object's start (as State has them, _begin its first byte)
        self._begin: i64 = st.begin
        self._start: i64 = st.start
        self._end: i64 = st.ptr
        # The groups' first and last places in turn, _count of them: those up to the last that took
        # part. Two groups' are here, more in a list, which most matches need not make.
        marks = st.marks
        n = st.lastmark + 1
        self._count: i64 = n
        self._mark0: i64 = marks[0] if n > 0 else i64(-1)
        self._mark1: i64 = marks[1] if n > 1 else i64(-1)
        self._mark2: i64 = marks[2] if n > 2 else i64(-1)
        self._mark3: i64 = marks[3] if n > 3 else i64(-1)
        self._marks: list[i64] = marks[:int(n)] if n > 4 else re._nothing

    def _index(self, group: int | str) -> int:
        if isinstance(group, str):
            i = self.re._names.get(group, -1)
        else:
            i = group
        if i < 0 or i > self.re.groups:
            raise IndexError("no such group")
        return i

    def _mark(self, k: int) -> i64:
        if self._count > 4:
            return self._marks[k]
        return self._mark0 if k == 0 else self._mark1 if k == 1 else self._mark2 if k == 2 else self._mark3

    def _from(self, i: int) -> i64:
        # where group i starts, a byte of the text; -1 where it took no part
        if i == 0:
            return self._start - self._begin
        k = 2 * i - 1
        if k >= self._count or self._mark(k - 1) < 0 or self._mark(k) < 0:
            return i64(-1)
        return self._mark(k - 1) - self._begin

    def _to(self, i: int) -> i64:
        # where group i, which took part, ends
        return (self._end if i == 0 else self._mark(2 * i - 1)) - self._begin

    def _part(self, i: int) -> AnyStr | None:
        a = self._from(i)
        if a < 0:
            return None
        return _cut(self.string, a, self._to(i))

    def group(self, group: int | str = 0, /) -> AnyStr | Any:
        """Return subgroup(s) of the match by indices or names.

        For 0 returns the entire match."""
        return self._part(self._index(group))

    def _whole(self) -> AnyStr:
        # group() and group(0), which always took part
        return _cut(self.string, self._start - self._begin, self._end - self._begin)

    def _several(self, *groups: int | str) -> tuple[AnyStr | Any, ...]:
        # group() of two or more
        out: list[AnyStr | Any] = []
        for group in groups:
            out.append(self.group(group))
        return tuple(out)

    def __getitem__(self, group: int | str, /) -> AnyStr | Any:
        """Return self[key]."""
        return self._part(self._index(group))

    def groups(self, default: AnyStr | None = None) -> tuple[AnyStr | Any, ...]:
        """Return a tuple containing all the subgroups of the match, from 1.

        default
          Is used for groups that did not participate in the match."""
        out: list[AnyStr | Any] = []
        for i in range(1, self.re.groups + 1):
            part = self._part(i)
            out.append(default if part is None else part)
        return tuple(out)

    def groupdict(self, default: AnyStr | None = None) -> dict[str, AnyStr | Any]:
        """Return a dictionary containing all the named subgroups of the match, keyed by the subgroup name.

        default
          Is used for groups that did not participate in the match."""
        out: dict[str, AnyStr | Any] = {}
        for name, i in self.re._names.items():
            part = self._part(i)
            out[name] = default if part is None else part
        return out

    def start(self, group: int | str = 0, /) -> int:
        """Return index of the start of the substring matched by group."""
        return _place(self.string, self._from(self._index(group)))

    def end(self, group: int | str = 0, /) -> int:
        """Return index of the end of the substring matched by group."""
        i = self._index(group)
        return _place(self.string, self._to(i)) if self._from(i) >= 0 else -1

    def span(self, group: int | str = 0, /) -> tuple[int, int]:
        """For match object m, return the 2-tuple (m.start(group), m.end(group))."""
        i = self._index(group)
        a = self._from(i)
        if a < 0:
            return -1, -1
        return _place(self.string, a), _place(self.string, self._to(i))

    def expand(self, template: AnyStr) -> AnyStr:
        """Return the string obtained by doing backslash substitution on the string template, as done by the sub() method."""
        return self._expand(self.re._template(template))

    def _expand(self, t: _Template[AnyStr]) -> AnyStr:
        out: list[AnyStr] = [t.literals[0]]
        for k in range(len(t.groups)):
            part = self._part(t.groups[k])
            if part is not None:
                out.append(part)
            out.append(t.literals[k + 1])
        return _joined(self.string, out)

    @property
    def regs(self) -> tuple[tuple[int, int], ...]:
        return tuple([self.span(i) for i in range(self.re.groups + 1)])

    @property
    def lastgroup(self) -> str | None:
        """The name of the last matched capturing group."""
        last = self.lastindex
        if last is not None:
            for name, i in self.re._names.items():
                if i == last:
                    return name
        return None

    def __repr__(self) -> str:
        a, b = self.span()
        return f"<re.Match object; span=({a}, {b}), match={repr(self._part(0))[:50]}>"


class Pattern[AnyStr: (str, bytes)]:
    """Compiled regular expression object."""

    def __init__(self, pattern: AnyStr, flags: int, code: list[int], groups: int, names: dict[str, int]) -> None:
        self.pattern: AnyStr = pattern   # The pattern string from which the RE object was compiled.
        self.flags: int = flags   # The regex matching flags.
        self.groups: int = groups   # The number of capturing groups in the pattern.
        self._names: dict[str, int] = names
        self._code: list[int] = code
        self._istext: bool = _is_text(pattern)
        self._linked: Program | None = None   # (made for the first match: many patterns are compiled and never used)
        self._templates: dict[AnyStr, _Template[AnyStr]] = {}
        self._nothing: list[i64] = []   # the list of marks of a match that needs none
        self._states: list[State] = []   # what matches run in, kept for the next ones

    @property
    def groupindex(self) -> dict[str, int]:
        """A dictionary mapping group names to group numbers."""
        return dict(self._names)

    def _program(self) -> Program:
        program = self._linked
        if program is None:   # (two threads may both make one: either will do)
            program = Program(self._code, self.groups, self._istext)
            self._linked = program
        return program

    def _state(self, string: AnyStr, pos: int, endpos: int) -> State:
        if not (-sys.maxsize - 1 <= pos <= sys.maxsize and -sys.maxsize - 1 <= endpos <= sys.maxsize):
            raise OverflowError("Python int too large to convert to C ssize_t")
        # one that an earlier call has left (_left), or a new one
        if len(self._states) > 0:
            try:
                st = self._states.pop()
            except IndexError:   # (another thread took it)
                return _state_of(self._program(), None, string, pos, endpos)
            return _state_of(self._program(), st, string, pos, endpos)
        return _state_of(self._program(), None, string, pos, endpos)

    def _left(self, st: State) -> None:
        # a call is done with st: the next one takes it (and it holds the text no longer)
        st.text = None
        if len(self._states) < 4:
            self._states.append(st)

    def _found(self, string: AnyStr, pos: int, endpos: int, st: State) -> Match[AnyStr]:
        n = len(string)
        return Match(self, string, max(0, min(pos, n)), max(0, min(endpos, n)), st)

    def match(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> Match[AnyStr] | None:
        """Matches zero or more characters at the beginning of the string."""
        st = self._state(string, pos, endpos)
        found = self._found(string, pos, endpos, st) if st.match() else None
        self._left(st)
        return found

    def fullmatch(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> Match[AnyStr] | None:
        """Matches against all of the string."""
        st = self._state(string, pos, endpos)
        st.match_all = True
        found = self._found(string, pos, endpos, st) if st.match() else None
        self._left(st)
        return found

    def search(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> Match[AnyStr] | None:
        """Scan through string looking for a match, and return a corresponding match object instance.

        Return None if no position in the string matches."""
        st = self._state(string, pos, endpos)
        found = self._found(string, pos, endpos, st) if st.search() else None
        self._left(st)
        return found

    def finditer(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> Iterator[Match[AnyStr]]:
        """Return an iterator over all non-overlapping matches for the RE pattern in string.

        For each match, the iterator returns a match object."""
        st = self._state(string, pos, endpos)
        while st.search():
            found = self._found(string, pos, endpos, st)
            st.advance()
            yield found
        self._left(st)

    def findall(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> list[Any]:
        """Return a list of all non-overlapping matches of pattern in string."""
        # (where the compiler knows the pattern's groups, it calls the function below that has the
        # result's own type)
        out: list[Any] = []
        if self.groups <= 1:
            for text in self._findall_texts(string, pos, endpos):
                out.append(text)
        else:
            for groups in self._findall_groups(string, pos, endpos):
                out.append(groups)
        return out

    def _counted(self, right: bool) -> None:
        # the compiler chose the function by the groups it counted in the pattern's text
        if not right:
            raise RuntimeError(f"re: the compiler counted the groups of {self.pattern!r} wrong; it has {self.groups}")

    def _findall_texts(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> list[AnyStr]:
        # findall() of a pattern with no group, or one
        self._counted(self.groups <= 1)
        st = self._state(string, pos, endpos)
        out: list[AnyStr] = []
        while st.search():
            if self.groups == 0:
                out.append(_cut(string, st.start - st.begin, st.ptr - st.begin))
            else:
                out.append(_marked(string, st, 0))
            st.advance()
        self._left(st)
        return out

    def _findall_groups(self, string: AnyStr, pos: int = 0, endpos: int = 4611686018427387903) -> list[tuple[AnyStr, ...]]:
        # findall() of a pattern with more groups
        self._counted(self.groups > 1)
        st = self._state(string, pos, endpos)
        out: list[tuple[AnyStr, ...]] = []
        while st.search():
            parts: list[AnyStr] = []
            for i in range(self.groups):
                parts.append(_marked(string, st, i))
            out.append(tuple(parts))
            st.advance()
        self._left(st)
        return out

    def split(self, string: AnyStr, maxsplit: int = 0) -> list[AnyStr | Any]:
        """Split string by the occurrences of pattern."""
        st = self._state(string, 0, _FAR)
        out: list[AnyStr | Any] = []
        last = st.begin
        n = 0
        while (maxsplit == 0 or n < maxsplit) and st.search():
            out.append(_cut(string, last - st.begin, st.start - st.begin))
            # add groups (if any)
            for i in range(self.groups):
                if 2 * i < st.lastmark and st.marks[2 * i] >= 0 and st.marks[2 * i + 1] >= 0:
                    out.append(_marked(string, st, i))
                else:
                    out.append(None)
            n += 1
            last = st.ptr
            st.advance()
        out.append(_cut(string, last - st.begin, st.end - st.begin))
        self._left(st)
        return out

    def _split_texts(self, string: AnyStr, maxsplit: int = 0) -> list[AnyStr]:
        # split() of a pattern without groups, whose result holds no None
        self._counted(self.groups == 0)
        st = self._state(string, 0, _FAR)
        out: list[AnyStr] = []
        last = st.begin
        n = 0
        while (maxsplit == 0 or n < maxsplit) and st.search():
            out.append(_cut(string, last - st.begin, st.start - st.begin))
            n += 1
            last = st.ptr
            st.advance()
        out.append(_cut(string, last - st.begin, st.end - st.begin))
        self._left(st)
        return out

    def sub(self, repl: AnyStr | Callable[[Match[AnyStr]], AnyStr], string: AnyStr, count: int = 0) -> AnyStr:
        """Return the string obtained by replacing the leftmost non-overlapping occurrences of pattern in string by the replacement repl."""
        return self.subn(repl, string, count)[0]

    def subn(self, repl: AnyStr | Callable[[Match[AnyStr]], AnyStr], string: AnyStr, count: int = 0) -> tuple[AnyStr, int]:
        """Return the tuple (new_string, number_of_subs_made) found by replacing the leftmost non-overlapping occurrences of pattern with the replacement repl."""
        template: _Template[AnyStr] | None = None
        if isinstance(repl, (str, bytes)):
            template = self._template(repl)
        st = self._state(string, 0, _FAR)
        out: list[AnyStr] = []
        last = st.begin
        n = 0
        while (count == 0 or n < count) and st.search():
            if last < st.start:
                # get segment before this match
                out.append(_cut(string, last - st.begin, st.start - st.begin))
            if template is None:
                if not isinstance(repl, (str, bytes)):
                    # pass match object through filter
                    out.append(repl(self._found(string, 0, _FAR, st)))
            else:
                out.append(template.literals[0])
                for k in range(len(template.groups)):
                    i = template.groups[k]
                    if i == 0:
                        out.append(_cut(string, st.start - st.begin, st.ptr - st.begin))
                    else:
                        out.append(_marked(string, st, i - 1))
                    out.append(template.literals[k + 1])
            n += 1
            last = st.ptr
            st.advance()
        # get segment following last match
        if last < st.end:
            out.append(_cut(string, last - st.begin, st.end - st.begin))
        self._left(st)
        return _joined(string, out), n

    def _template(self, repl: AnyStr) -> _Template[AnyStr]:
        known = self._templates.get(repl)
        if known is not None:
            return known
        literals, groups = parse_template(_decoded(repl), self._istext, self.groups, self._names)
        t = _Template([_encoded(repl, x) for x in literals], groups)
        if len(self._templates) >= _MAXTEMPLATES:
            self._templates.clear()
        self._templates[repl] = t
        return t

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Pattern):
            return NotImplemented
        return self.flags == other.flags and self._code == other._code and self.pattern == other.pattern

    def __hash__(self) -> int:
        return hash(self.pattern) ^ self.flags

    def __repr__(self) -> str:
        # Omit re.UNICODE for valid string patterns.
        flags = self.flags
        if self._istext and flags & (4 | 32 | 256) == 32:
            flags &= ~32
        text = repr(self.pattern)[:200]
        return f"re.compile({text}, {_flags_text(flags)})" if flags != 0 else f"re.compile({text})"


# -- a text, a str or a bytes ---------------------------------------------------------------------------

def _is_text[AnyStr: (str, bytes)](s: AnyStr) -> bool:
    if isinstance(s, str):
        return True
    else:
        return False


def _state_of[AnyStr: (str, bytes)](program: Program, st: State | None, string: AnyStr, pos: int, endpos: int) -> State:
    n = len(string)
    if isinstance(string, str):
        text = text_of_str(string)
        begin = str_start()
        start = begin
        end = begin + str_size(string)
        if pos > 0:
            start = begin + offset_of_index(string, i64(min(pos, n)))
        if endpos < n:
            end = begin + offset_of_index(string, i64(max(0, endpos)))
    else:
        text = text_of_bytes(string)
        begin = bytes_start()
        start = begin + i64(max(0, min(pos, n)))
        end = begin + i64(max(0, min(endpos, n)))
    if st is None:
        return State(program, text, begin, start, end)
    st.again(text, begin, start, end)
    return st


def _cut[AnyStr: (str, bytes)](string: AnyStr, a: i64, b: i64) -> AnyStr:
    # the part between two places in bytes
    if isinstance(string, str):
        return part_of(string, a, b)
    else:
        return string[int(a):int(b)]


def _marked[AnyStr: (str, bytes)](string: AnyStr, st: State, i: int) -> AnyStr:
    # the group's text, empty where it took no part
    if 2 * i < st.lastmark and st.marks[2 * i] >= 0 and st.marks[2 * i + 1] >= 0:
        return _cut(string, st.marks[2 * i] - st.begin, st.marks[2 * i + 1] - st.begin)
    return string[:0]


def _place[AnyStr: (str, bytes)](string: AnyStr, at: i64) -> int:
    # a place in bytes as an index
    if at < 0:
        return -1
    if isinstance(string, str):
        return int(index_of_offset(string, at))
    else:
        return int(at)


def _joined[AnyStr: (str, bytes)](like: AnyStr, parts: list[AnyStr]) -> AnyStr:
    if len(parts) == 1:
        return parts[0]
    return like[:0].join(parts)


def _decoded[AnyStr: (str, bytes)](s: AnyStr) -> str:
    if isinstance(s, str):
        return s
    else:
        return s.decode("latin-1")


def _encoded[AnyStr: (str, bytes)](like: AnyStr, s: str) -> AnyStr:
    if isinstance(like, str):
        return s
    else:
        return s.encode("latin-1")


# --------------------------------------------------------------------
# public interface

def match[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, flags: int = 0) -> Match[AnyStr] | None:
    """Try to apply the pattern at the start of the string, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).match(string)


def fullmatch[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, flags: int = 0) -> Match[AnyStr] | None:
    """Try to apply the pattern to all of the string, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).fullmatch(string)


def search[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, flags: int = 0) -> Match[AnyStr] | None:
    """Scan through string looking for a match to the pattern, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).search(string)


def sub[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], repl: AnyStr | Callable[[Match[AnyStr]], AnyStr],
                              string: AnyStr, count: int = 0, flags: int = 0) -> AnyStr:
    """Return the string obtained by replacing the leftmost
    non-overlapping occurrences of the pattern in string by the
    replacement repl.  repl can be either a string or a callable;
    if a string, backslash escapes in it are processed.  If it is
    a callable, it's passed the Match object and must return
    a replacement string to be used."""
    return compile(pattern, flags).sub(repl, string, count)


def subn[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], repl: AnyStr | Callable[[Match[AnyStr]], AnyStr],
                               string: AnyStr, count: int = 0, flags: int = 0) -> tuple[AnyStr, int]:
    """Return a 2-tuple containing (new_string, number).
    new_string is the string obtained by replacing the leftmost
    non-overlapping occurrences of the pattern in the source
    string by the replacement repl.  number is the number of
    substitutions that were made. repl can be either a string or a
    callable; if a string, backslash escapes in it are processed.
    If it is a callable, it's passed the Match object and must
    return a replacement string to be used."""
    return compile(pattern, flags).subn(repl, string, count)


def split[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, maxsplit: int = 0,
                                flags: int = 0) -> list[AnyStr | Any]:
    """Split the source string by the occurrences of the pattern,
    returning a list containing the resulting substrings.  If
    capturing parentheses are used in pattern, then the text of all
    groups in the pattern are also returned as part of the resulting
    list.  If maxsplit is nonzero, at most maxsplit splits occur,
    and the remainder of the string is returned as the final element
    of the list."""
    return compile(pattern, flags).split(string, maxsplit)


def findall[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, flags: int = 0) -> list[Any]:
    """Return a list of all non-overlapping matches in the string.

    If one or more capturing groups are present in the pattern, return
    a list of groups; this will be a list of tuples if the pattern
    has more than one group.

    Empty matches are included in the result."""
    return compile(pattern, flags).findall(string)


def finditer[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], string: AnyStr, flags: int = 0) -> Iterator[Match[AnyStr]]:
    """Return an iterator over all non-overlapping matches in the
    string.  For each match, the iterator returns a Match object.

    Empty matches are included in the result."""
    return compile(pattern, flags).finditer(string)


def compile[AnyStr: (str, bytes)](pattern: AnyStr | Pattern[AnyStr], flags: int = 0) -> Pattern[AnyStr]:
    "Compile a regular expression pattern, returning a Pattern object."
    if isinstance(pattern, Pattern):
        if flags != 0:
            raise ValueError("cannot process flags argument with a compiled pattern")
        return pattern
    return _compile(pattern, flags)


def purge() -> None:
    "Clear the regular expression caches"
    _strs.clear()
    _bytes.clear()


def escape[AnyStr: (str, bytes)](pattern: AnyStr) -> AnyStr:
    """
    Escape special characters in a string.
    """
    # closing ')', '}' and ']'
    # '-' (a range in character set)
    # '&', '~', (extended character set operations)
    # '#' (comment) and WHITESPACE (ignored) in verbose mode
    out: list[str] = []
    for c in _decoded(pattern):
        if c in "()[]{}?*+-|^$\\.&~# \t\n\r\v\f":
            out.append("\\")
        out.append(c)
    return _encoded(pattern, "".join(out))


# --------------------------------------------------------------------
# internals

# The compiled patterns, the least recently made first (a dict keeps the insertion order).
_MAXCACHE: Final = 512
_MAXTEMPLATES: Final = 512
_strs: dict[tuple[str, int], Pattern[str]] = {}
_bytes: dict[tuple[str, int], Pattern[bytes]] = {}


def _oldest[V](cache: dict[tuple[str, int], V]) -> tuple[str, int]:
    for key in cache:
        return key
    raise KeyError("an empty cache")


def _compile[AnyStr: (str, bytes)](pattern: AnyStr, flags: int) -> Pattern[AnyStr]:
    # internal: compile pattern
    if isinstance(pattern, str):
        known = _strs.get((pattern, flags))
        if known is not None:
            return known
        p = _make(pattern, pattern, flags)
        if flags & SRE_FLAG_DEBUG == 0:
            if len(_strs) >= _MAXCACHE:
                # Drop the oldest item.
                del _strs[_oldest(_strs)]
            _strs[(pattern, flags)] = p
        return p
    else:
        text = pattern.decode("latin-1")
        found = _bytes.get((text, flags))
        if found is not None:
            return found
        q = _make(pattern, text, flags)
        if flags & SRE_FLAG_DEBUG == 0:
            if len(_bytes) >= _MAXCACHE:
                del _bytes[_oldest(_bytes)]
            _bytes[(text, flags)] = q
        return q


def _make[AnyStr: (str, bytes)](pattern: AnyStr, text: str, flags: int) -> Pattern[AnyStr]:
    p = parse(text, _is_text(pattern), flags)
    code = make_code(p, flags)
    if flags & SRE_FLAG_DEBUG != 0:
        print()
        dis(code)
    return Pattern(pattern, flags | p.state.flags, code, p.state.groups() - 1, p.state.groupdict)
