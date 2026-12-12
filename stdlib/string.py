# SPDX-License-Identifier: MIT AND PSF-2.0
"""string: the constants (CPython 3.14's values), capwords() and Template.

Template is CPython 3.14's for its default pattern: `$identifier`, `${identifier}` and `$$`,
with ids of ASCII letters, digits and underscores (`[_a-z][_a-z0-9]*`, case does not matter).
CPython compiles a regular expression (Lib/string/__init__.py); here a hand-written scanner
follows the same pattern, so what matches and where is the same. Narrower than CPython: the
pattern is fixed, so Template is `@final` and subclassing it (to override `delimiter`,
`idpattern`, `braceidpattern`, `flags` or `pattern`) is a compile-time error rather than a
silent difference; the mapping is a `dict[str, str]` passed positionally (CPython also takes
keyword arguments, any Mapping, and converts the value with str()).

Template's behaviour and messages, and the public docstrings, are CPython 3.14's
Lib/string/__init__.py. Copyright (c)
2001 Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement,
with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: a scanner over the default pattern instead of the compiled regular expression, the
dict-only positional signature, and the subclass recompilation left out.
"""

from typing import Final, final

whitespace: Final = " \t\n\r\x0b\x0c"
ascii_lowercase: Final = "abcdefghijklmnopqrstuvwxyz"
ascii_uppercase: Final = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
ascii_letters: Final = ascii_lowercase + ascii_uppercase
digits: Final = "0123456789"
hexdigits: Final = digits + "abcdef" + "ABCDEF"
octdigits: Final = "01234567"
punctuation: Final = r"""!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~"""
printable: Final = digits + ascii_letters + punctuation + whitespace


def capwords(s: str, sep: str | None = None) -> str:
    """capwords(s [,sep]) -> string

    Split the argument into words using split, capitalize each
    word using capitalize, and join the capitalized words using
    join.  If the optional second argument sep is absent or None,
    runs of whitespace characters are replaced by a single space
    and leading and trailing whitespace are removed, otherwise
    sep is used to split and join the words.
    """
    # s split by sep (by runs of whitespace when it is None), each word capitalized, joined by
    # sep (a space when it is None or empty).
    words = s.split() if sep is None else s.split(sep)
    joiner = " " if sep is None or sep == "" else sep
    return joiner.join([w.capitalize() for w in words])


# -- Template ------------------------------------------------------------------------------
#
# The default pattern is `\$(?: $$ | id | \{id\} | )` with id = `[_a-z][_a-z0-9]*` under the
# ASCII flag: the scanner below tries the alternatives in that order where a `$` is, and the
# invalid one matches the empty string, so any other `$` is invalid and consumes no more than
# itself.


def _is_id_start(c: str) -> bool:
    """Whether c, one code point, starts an id: an ASCII letter or an underscore."""
    return c == "_" or ("a" <= c <= "z") or ("A" <= c <= "Z")


def _is_id_cont(c: str) -> bool:
    """Whether c continues an id: a start's characters or an ASCII digit."""
    return _is_id_start(c) or ("0" <= c <= "9")


@final
class Template:
    """A string class for supporting $-substitutions."""
    # $-substitution, as CPython's Template with its default pattern.
    #
    # Narrower than CPython: the pattern is fixed (Template is final, so no subclass overrides
    # delimiter/idpattern) and the mapping is a dict[str, str] given positionally (no keywords).

    def __init__(self, template: str) -> None:
        self.template = template

    def _invalid(self, i: int) -> None:
        """CPython's ValueError for the invalid placeholder whose (empty) match starts at i."""
        lines = self.template[:i].splitlines(keepends=True)
        if len(lines) == 0:
            colno = 1
            lineno = 1
        else:
            colno = i - len("".join(lines[:-1]))
            lineno = len(lines)
        raise ValueError(f"Invalid placeholder in string: line {lineno}, col {colno}")

    def _match(self, i: int) -> tuple[str, str, int]:
        """What the pattern matches after a `$` at i - 1: (kind, id, index after the match).
        kind is "escaped", "named", "braced" or "invalid" (which matches the empty string)."""
        t = self.template
        n = len(t)
        if i >= n:
            return ("invalid", "", i)
        c = t[i]
        if c == "$":
            return ("escaped", "", i + 1)
        if _is_id_start(c):
            k = i + 1
            while k < n and _is_id_cont(t[k]):
                k += 1
            return ("named", t[i:k], k)
        if c == "{":
            k = i + 1
            if k < n and _is_id_start(t[k]):
                m = k + 1
                while m < n and _is_id_cont(t[m]):
                    m += 1
                if m < n and t[m] == "}":
                    return ("braced", t[k:m], m + 1)
        return ("invalid", "", i)

    def _substitute(self, mapping: dict[str, str], safe: bool) -> str:
        """The template substituted from mapping; when safe, a missing id and an invalid
        placeholder stay as written, otherwise they are CPython's KeyError and ValueError."""
        out: list[str] = []
        i = 0
        n = len(self.template)
        while i < n:
            j = self.template.find("$", i)
            if j < 0:
                out.append(self.template[i:])
                break
            out.append(self.template[i:j])
            kind, name, k = self._match(j + 1)
            if kind == "escaped":
                out.append("$")
            elif kind == "invalid":
                if safe:
                    out.append("$")
                else:
                    self._invalid(j + 1)
            elif name in mapping:
                out.append(str(mapping[name]))
            elif safe:
                out.append(self.template[j:k])
            else:
                out.append(str(mapping[name]))
            i = k
        return "".join(out)

    def substitute(self, mapping: dict[str, str] | None = None, /) -> str:
        """The template with each $placeholder replaced by mapping[id]: a missing id is a
        KeyError, an invalid placeholder a ValueError, as in CPython."""
        if mapping is None:
            return self._substitute({}, False)
        return self._substitute(mapping, False)

    def safe_substitute(self, mapping: dict[str, str] | None = None, /) -> str:
        """As substitute(), but a missing id and an invalid placeholder stay as written."""
        if mapping is None:
            return self._substitute({}, True)
        return self._substitute(mapping, True)

    def is_valid(self) -> bool:
        """Whether the template has no invalid placeholder."""
        i = 0
        n = len(self.template)
        while i < n:
            j = self.template.find("$", i)
            if j < 0:
                return True
            kind, _name, k = self._match(j + 1)
            if kind == "invalid":
                return False
            i = k
        return True

    def get_identifiers(self) -> list[str]:
        """The ids the template names, each once, in the order they first appear."""
        ids: list[str] = []
        i = 0
        n = len(self.template)
        while i < n:
            j = self.template.find("$", i)
            if j < 0:
                break
            kind, name, k = self._match(j + 1)
            if (kind == "named" or kind == "braced") and name not in ids:
                ids.append(name)
            i = k
        return ids
