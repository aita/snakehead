# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""re for dynamic code: the functions, Pattern and Match (compiler/ocaml/src/syntax/twins.ml).

A Pattern of stdlib/re is one of str or one of bytes, which the program's types say. Here each holds one or the
other, and the texts it is given tell them apart as CPython does. The docstrings are those of CPython 3.14's Lib/re
and Modules/_sre. Copyright (c) 1997-2001 by Secret Labs AB; Copyright (c) 2001 Python Software Foundation; All Rights
Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this
repository).
"""

import re
from collections.abc import Iterator

_END = 9223372036854775807


def _no_text(string, of_str):
    """The TypeError for what is no text of the pattern's kind"""
    if isinstance(string, str):
        return TypeError("cannot use a bytes pattern on a string-like object")
    if of_str and isinstance(string, (bytes, bytearray)):
        return TypeError("cannot use a string pattern on a bytes-like object")
    return TypeError(f"expected string or bytes-like object, got '{type(string).__name__}'")


def _str(string) -> str:
    if isinstance(string, str):
        return string
    raise _no_text(string, True)


def _bytes(string) -> bytes:
    if isinstance(string, bytes):
        return string
    if isinstance(string, bytearray):
        return bytes(string)
    raise _no_text(string, False)


def _group(group):
    """A group's number or name; what is neither names none"""
    if isinstance(group, (int, str)):
        return group
    raise IndexError("no such group")


class mappingproxy:
    """Read-only proxy of a mapping: what Pattern.groupindex gives."""

    def __init__(self, mapping):
        self._snk_d = mapping

    def __len__(self):
        return len(self._snk_d)

    def __iter__(self):
        return iter(self._snk_d)

    def __reversed__(self):
        return reversed(self._snk_d)

    def __contains__(self, key):
        return key in self._snk_d

    def __getitem__(self, key):
        return self._snk_d[key]

    def __eq__(self, other):
        return self._snk_d == (other._snk_d if isinstance(other, mappingproxy) else other)

    def __hash__(self):
        return hash(self._snk_d)   # (the TypeError of a dict)

    def __or__(self, other):
        if not isinstance(other, (dict, mappingproxy)):
            return NotImplemented
        return self._snk_d | (other._snk_d if isinstance(other, mappingproxy) else other)

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        return other | self._snk_d

    def __str__(self):
        return str(self._snk_d)

    def __repr__(self):
        return f"mappingproxy({self._snk_d!r})"

    def get(self, key, default=None, /):
        """Return the value for key if key is in the mapping, else default."""
        return self._snk_d.get(key, default)

    def keys(self):
        """D.keys() -> a set-like object providing a view on D's keys"""
        return self._snk_d.keys()

    def values(self):
        """D.values() -> an object providing a view on D's values"""
        return self._snk_d.values()

    def items(self):
        """D.items() -> a set-like object providing a view on D's items"""
        return self._snk_d.items()

    def copy(self):
        """D.copy() -> a shallow copy of D"""
        return self._snk_d.copy()


class Match:
    """The result of re.match() and re.search().
    Match objects always have a boolean value of True."""

    def __init__(self, of, string, s: re.Match[str] | None, b: re.Match[bytes] | None):
        self.re = of   # The regular expression object.
        self.string = string   # The string passed to match() or search().
        self._snk_s: re.Match[str] | None = s
        self._snk_b: re.Match[bytes] | None = b

    def _snk_of_b(self) -> re.Match[bytes]:
        b: re.Match[bytes] | None = self._snk_b
        if b is None:
            raise RuntimeError("a match of neither a str nor a bytes")
        return b

    def _snk_one(self, group):
        if self._snk_s is not None:
            return self._snk_s[_group(group)]
        return self._snk_of_b()[_group(group)]

    def group(self, *groups):
        """group([group1, ...]) -> str or tuple.
        Return subgroup(s) of the match by indices or names.
        For 0 returns the entire match."""
        if not groups:
            return self._snk_s.group() if self._snk_s is not None else self._snk_of_b().group()
        if len(groups) == 1:
            return self._snk_one(groups[0])
        return tuple([self._snk_one(g) for g in groups])

    def __getitem__(self, group, /):
        """Return self[key]."""
        return self._snk_one(group)

    def groups(self, default=None):
        """Return a tuple containing all the subgroups of the match, from 1.

        default
          Is used for groups that did not participate in the match."""
        out = []
        for i in range(1, self.re.groups + 1):
            part = self._snk_one(i)
            out.append(default if part is None else part)
        return tuple(out)

    def groupdict(self, default=None):
        """Return a dictionary containing all the named subgroups of the match, keyed by the subgroup name.

        default
          Is used for groups that did not participate in the match."""
        out = {}
        for name in self.re.groupindex:
            part = self._snk_one(name)
            out[name] = default if part is None else part
        return out

    def start(self, group=0, /):
        """Return index of the start of the substring matched by group."""
        return self._snk_s.start(_group(group)) if self._snk_s is not None else self._snk_of_b().start(_group(group))

    def end(self, group=0, /):
        """Return index of the end of the substring matched by group."""
        return self._snk_s.end(_group(group)) if self._snk_s is not None else self._snk_of_b().end(_group(group))

    def span(self, group=0, /):
        """For match object m, return the 2-tuple (m.start(group), m.end(group))."""
        return self.start(group), self.end(group)

    def expand(self, template):
        """Return the string obtained by doing backslash substitution on the string template, as done by the sub() method."""
        if self._snk_s is not None:
            return self._snk_s.expand(_str(template))
        return self._snk_of_b().expand(_bytes(template))

    @property
    def pos(self):
        """The index into the string at which the RE engine started looking for a match."""
        return self._snk_s.pos if self._snk_s is not None else self._snk_of_b().pos

    @property
    def endpos(self):
        """The index into the string beyond which the RE engine will not go."""
        return self._snk_s.endpos if self._snk_s is not None else self._snk_of_b().endpos

    @property
    def lastindex(self):
        """The integer index of the last matched capturing group."""
        return self._snk_s.lastindex if self._snk_s is not None else self._snk_of_b().lastindex

    @property
    def lastgroup(self):
        """The name of the last matched capturing group."""
        return self._snk_s.lastgroup if self._snk_s is not None else self._snk_of_b().lastgroup

    @property
    def regs(self):
        return tuple([self.span(i) for i in range(self.re.groups + 1)])

    def __repr__(self):
        return repr(self._snk_s) if self._snk_s is not None else repr(self._snk_of_b())


def _each_str(of, string, found: Iterator[re.Match[str]]):
    while True:
        m: re.Match[str] | None = next(found, None)
        if m is None:
            return
        yield Match(of, string, m, None)


def _each_bytes(of, string, found: Iterator[re.Match[bytes]]):
    while True:
        m: re.Match[bytes] | None = next(found, None)
        if m is None:
            return
        yield Match(of, string, None, m)


class Pattern:
    """Compiled regular expression object."""

    def __init__(self, s: re.Pattern[str] | None, b: re.Pattern[bytes] | None):
        self._snk_s: re.Pattern[str] | None = s
        self._snk_b: re.Pattern[bytes] | None = b
        self.groups: int = self._snk_s.groups if self._snk_s is not None else self._snk_of_b().groups   # The number of capturing groups in the pattern.

    def _snk_of_b(self) -> re.Pattern[bytes]:
        b: re.Pattern[bytes] | None = self._snk_b
        if b is None:
            raise RuntimeError("a pattern of neither a str nor a bytes")
        return b

    @property
    def pattern(self):
        """The pattern string from which the RE object was compiled."""
        return self._snk_s.pattern if self._snk_s is not None else self._snk_of_b().pattern

    @property
    def flags(self):
        """The regex matching flags."""
        return self._snk_s.flags if self._snk_s is not None else self._snk_of_b().flags

    @property
    def groupindex(self):
        """A dictionary mapping group names to group numbers."""
        names: dict[str, int] = self._snk_s.groupindex if self._snk_s is not None else self._snk_of_b().groupindex
        return mappingproxy({name: names[name] for name in names})

    def _snk_of_str(self, string, m: re.Match[str] | None):
        return None if m is None else Match(self, string, m, None)

    def _snk_of_bytes(self, string, m: re.Match[bytes] | None):
        return None if m is None else Match(self, string, None, m)

    def match(self, string, pos=0, endpos=_END):
        """Matches zero or more characters at the beginning of the string."""
        if self._snk_s is not None:
            return self._snk_of_str(string, self._snk_s.match(_str(string), pos, endpos))
        return self._snk_of_bytes(string, self._snk_of_b().match(_bytes(string), pos, endpos))

    def fullmatch(self, string, pos=0, endpos=_END):
        """Matches against all of the string."""
        if self._snk_s is not None:
            return self._snk_of_str(string, self._snk_s.fullmatch(_str(string), pos, endpos))
        return self._snk_of_bytes(string, self._snk_of_b().fullmatch(_bytes(string), pos, endpos))

    def search(self, string, pos=0, endpos=_END):
        """Scan through string looking for a match, and return a corresponding match object instance.

        Return None if no position in the string matches."""
        if self._snk_s is not None:
            return self._snk_of_str(string, self._snk_s.search(_str(string), pos, endpos))
        return self._snk_of_bytes(string, self._snk_of_b().search(_bytes(string), pos, endpos))

    def finditer(self, string, pos=0, endpos=_END):
        """Return an iterator over all non-overlapping matches for the RE pattern in string.

        For each match, the iterator returns a match object."""
        if self._snk_s is not None:
            return _each_str(self, string, self._snk_s.finditer(_str(string), pos, endpos))
        return _each_bytes(self, string, self._snk_of_b().finditer(_bytes(string), pos, endpos))

    def findall(self, string, pos=0, endpos=_END):
        """Return a list of all non-overlapping matches of pattern in string."""
        out = []
        for m in self.finditer(string, pos, endpos):
            if self.groups <= 1:
                out.append(m.group(self.groups) or m.string[:0])
            else:
                out.append(m.groups(m.string[:0]))
        return out

    def split(self, string, maxsplit=0):
        """Split string by the occurrences of pattern."""
        out = []
        if self._snk_s is not None:
            for s in self._snk_s.split(_str(string), maxsplit):
                out.append(s)
        else:
            for b in self._snk_of_b().split(_bytes(string), maxsplit):
                out.append(b)
        return out

    def sub(self, repl, string, count=0):
        """Return the string obtained by replacing the leftmost non-overlapping occurrences of pattern in string by the replacement repl."""
        return self.subn(repl, string, count)[0]

    def subn(self, repl, string, count=0):
        """Return the tuple (new_string, number_of_subs_made) found by replacing the leftmost non-overlapping occurrences of pattern with the replacement repl."""
        if not callable(repl):
            if self._snk_s is not None:
                return self._snk_s.subn(_str(repl), _str(string), count)
            return self._snk_of_b().subn(_bytes(repl), _bytes(string), count)
        out = []
        last = n = 0
        for m in self.finditer(string):
            if count and n >= count:
                break
            if last < m.start():
                out.append(string[last:m.start()])
            item = repl(m)
            if item is not None:
                out.append(item)
            last = m.end()
            n += 1
        if last < len(string):
            out.append(string[last:])
        return string[:0].join(out), n

    def __eq__(self, other):
        if not isinstance(other, Pattern):
            return NotImplemented
        if self is other:
            return True
        return self.flags == other.flags and type(self.pattern) is type(other.pattern) and self.pattern == other.pattern

    def __hash__(self):
        return hash((self.flags, self.pattern))

    def __repr__(self):
        return repr(self._snk_s) if self._snk_s is not None else repr(self._snk_of_b())


_MAXCACHE = 512
_known = {}


def compile(pattern, flags: int = 0):
    "Compile a regular expression pattern, returning a Pattern object."
    if isinstance(pattern, Pattern):
        if flags:
            raise ValueError("cannot process flags argument with a compiled pattern")
        return pattern
    if not isinstance(pattern, (str, bytes)):
        raise TypeError("first argument must be string or compiled pattern")
    bits = flags
    key = (type(pattern), pattern, bits)
    p = _known.get(key)
    if p is None:
        p = Pattern(re.compile(_str(pattern), bits), None) if isinstance(pattern, str) else Pattern(None, re.compile(_bytes(pattern), bits))
        if len(_known) >= _MAXCACHE:
            _known.clear()
        if not bits & 128:   # (DEBUG)
            _known[key] = p
    return p


def match(pattern, string, flags: int = 0):
    """Try to apply the pattern at the start of the string, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).match(string)


def fullmatch(pattern, string, flags: int = 0):
    """Try to apply the pattern to all of the string, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).fullmatch(string)


def search(pattern, string, flags: int = 0):
    """Scan through string looking for a match to the pattern, returning
    a Match object, or None if no match was found."""
    return compile(pattern, flags).search(string)


def sub(pattern, repl, string, count=0, flags: int = 0):
    """Return the string obtained by replacing the leftmost
    non-overlapping occurrences of the pattern in string by the
    replacement repl.  repl can be either a string or a callable;
    if a string, backslash escapes in it are processed.  If it is
    a callable, it's passed the Match object and must return
    a replacement string to be used."""
    return compile(pattern, flags).sub(repl, string, count)


def subn(pattern, repl, string, count=0, flags: int = 0):
    """Return a 2-tuple containing (new_string, number).
    new_string is the string obtained by replacing the leftmost
    non-overlapping occurrences of the pattern in the source
    string by the replacement repl.  number is the number of
    substitutions that were made. repl can be either a string or a
    callable; if a string, backslash escapes in it are processed.
    If it is a callable, it's passed the Match object and must
    return a replacement string to be used."""
    return compile(pattern, flags).subn(repl, string, count)


def split(pattern, string, maxsplit=0, flags: int = 0):
    """Split the source string by the occurrences of the pattern,
    returning a list containing the resulting substrings.  If
    capturing parentheses are used in pattern, then the text of all
    groups in the pattern are also returned as part of the resulting
    list.  If maxsplit is nonzero, at most maxsplit splits occur,
    and the remainder of the string is returned as the final element
    of the list."""
    return compile(pattern, flags).split(string, maxsplit)


def findall(pattern, string, flags: int = 0):
    """Return a list of all non-overlapping matches in the string.

    If one or more capturing groups are present in the pattern, return
    a list of groups; this will be a list of tuples if the pattern
    has more than one group.

    Empty matches are included in the result."""
    return compile(pattern, flags).findall(string)


def finditer(pattern, string, flags: int = 0):
    """Return an iterator over all non-overlapping matches in the
    string.  For each match, the iterator returns a Match object.

    Empty matches are included in the result."""
    return compile(pattern, flags).finditer(string)


def escape(pattern):
    """
    Escape special characters in a string.
    """
    if isinstance(pattern, str):
        return re.escape(_str(pattern))
    return re.escape(_bytes(pattern))


def purge():
    "Clear the regular expression caches"
    _known.clear()
    re.purge()
