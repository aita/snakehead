# SPDX-License-Identifier: MIT AND PSF-2.0
"""Filename matching with shell patterns.

fnmatch(FILENAME, PATTERN) matches according to the local convention.
fnmatchcase(FILENAME, PATTERN) always takes case in account.

The function translate(PATTERN) returns a regular expression
corresponding to PATTERN.  (It does not compile it.)

This is CPython 3.14's Lib/fnmatch.py. Copyright (c) 2001 Python Software Foundation; All
Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE
(stdlib/LICENSE-CPYTHON in this repository).
Changes: names and patterns are strs; matched without a regular expression.
"""

import sys
from collections.abc import Iterable

from snakehead_pattern import Pattern, join_translated_parts, translate_part

__all__ = ["filter", "filterfalse", "fnmatch", "fnmatchcase", "translate"]


def _normcase(s: str) -> str:
    """os.path.normcase(), without the rest of os.path."""
    if sys.platform == "win32":
        return s.replace("/", "\\").lower()
    return s


# the patterns seen last, as CPython keeps those it compiled
_kept: dict[str, Pattern] = {}


def _pattern(pat: str) -> Pattern:
    pattern = _kept.get(pat)
    if pattern is None:
        pattern = Pattern(pat, False)
        if len(_kept) >= 256:
            _kept.clear()
        _kept[pat] = pattern
    return pattern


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
    return _pattern(_normcase(pat)).matches(_normcase(name))


def filter(names: Iterable[str], pat: str) -> list[str]:
    """Construct a list from those elements of the iterable NAMES that match PAT."""
    pattern = _pattern(_normcase(pat))
    return [name for name in names if pattern.matches(_normcase(name))]


def filterfalse(names: Iterable[str], pat: str) -> list[str]:
    """Construct a list from those elements of the iterable NAMES that do not match PAT."""
    pattern = _pattern(_normcase(pat))
    return [name for name in names if not pattern.matches(_normcase(name))]


def fnmatchcase(name: str, pat: str) -> bool:
    """Test whether FILENAME matches PATTERN, including case.

    This is a version of fnmatch() which doesn't case-normalize
    its arguments.
    """
    return _pattern(pat).matches(name)


def translate(pat: str) -> str:
    """Translate a shell PATTERN to a regular expression.

    There is no way to quote meta-characters.
    """

    parts, star_indices = translate_part(pat, "*", ".")
    return join_translated_parts(parts, star_indices)
