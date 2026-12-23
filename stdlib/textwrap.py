# SPDX-License-Identifier: MIT AND PSF-2.0
"""textwrap (tier 2): dedent and indent, adapted from CPython 3.14's.

Not yet (COMPILER.md, Not yet): wrap, fill, shorten and TextWrapper (CPython splits words with
re, tier 3).

Adapted from CPython 3.14's Lib/textwrap.py (dedent and indent, with
their docstrings), which says:
Copyright (C) 1999-2001 Gregory P. Ward.
Copyright (C) 2002 Python Software Foundation.
Written by Greg Ward <gward@python.net>
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: type annotations; min()/max() without default=, and dedent's margin
loop as a while loop; indent's two loops as one; no TypeError for a value other than a str (the
checker refuses one).
"""

from collections.abc import Callable

__all__ = ["dedent", "indent"]


def dedent(text: str) -> str:
    """Remove any common leading whitespace from every line in `text`.

    This can be used to make triple-quoted strings line up with the left
    edge of the display, while still presenting them in the source code
    in indented form.

    Note that tabs and spaces are both treated as whitespace, but they
    are not equal: the lines "  hello" and "\\thello" are
    considered to have no common leading whitespace.

    Entirely blank lines are normalized to a newline character.
    """
    # text without the whitespace every line begins with (tabs and spaces are not equal);
    # lines of whitespace alone become empty.
    lines = text.split("\n")
    # the length of the common leading whitespace: CPython's os.path.commonprefix() of the
    # smallest and the largest line that is not blank
    non_blank_lines = [ln for ln in lines if ln and not ln.isspace()]
    l1 = min(non_blank_lines) if non_blank_lines else ""
    l2 = max(non_blank_lines) if non_blank_lines else ""
    margin = 0
    # CPython: for margin, c in enumerate(l1): if c != l2[margin] or c not in " \t": break
    # (l1 holds a character other than a space or a tab, so the loop always breaks)
    while margin < len(l1) and l1[margin] == l2[margin] and l1[margin] in " \t":
        margin += 1
    return "\n".join([ln[margin:] if not ln.isspace() else "" for ln in lines])


def indent(text: str, prefix: str, predicate: Callable[[str], bool] | None = None) -> str:
    """Adds 'prefix' to the beginning of selected lines in 'text'.

    If 'predicate' is provided, 'prefix' will only be added to the lines
    where 'predicate(line)' is True. If 'predicate' is not provided,
    it will default to adding 'prefix' to all non-empty lines that do not
    consist solely of whitespace characters.
    """
    # prefix added to the lines of text for which predicate is true (by default, the lines
    # that are not whitespace alone).
    prefixed_lines: list[str] = []
    for line in text.splitlines(True):
        if (not line.isspace()) if predicate is None else predicate(line):
            prefixed_lines.append(prefix)
        prefixed_lines.append(line)
    return "".join(prefixed_lines)
