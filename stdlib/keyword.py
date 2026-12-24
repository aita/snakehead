# SPDX-License-Identifier: MIT AND PSF-2.0
"""Keywords (from "Grammar/python.gram")

Snakehead: iskeyword() and issoftkeyword() take a str.

The lists are CPython 3.14's Lib/keyword.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; iskeyword() and issoftkeyword() as functions.
"""

from typing import Final

__all__ = ["iskeyword", "issoftkeyword", "kwlist", "softkwlist"]

kwlist: list[str] = [
    'False',
    'None',
    'True',
    'and',
    'as',
    'assert',
    'async',
    'await',
    'break',
    'class',
    'continue',
    'def',
    'del',
    'elif',
    'else',
    'except',
    'finally',
    'for',
    'from',
    'global',
    'if',
    'import',
    'in',
    'is',
    'lambda',
    'nonlocal',
    'not',
    'or',
    'pass',
    'raise',
    'return',
    'try',
    'while',
    'with',
    'yield'
]

softkwlist: list[str] = [
    '_',
    'case',
    'match',
    'type'
]

_KEYWORDS: Final = frozenset(kwlist)
_SOFT: Final = frozenset(softkwlist)


def iskeyword(s: str, /) -> bool:
    """x.__contains__(y) <==> y in x."""
    return s in _KEYWORDS


def issoftkeyword(s: str, /) -> bool:
    """x.__contains__(y) <==> y in x."""
    return s in _SOFT
