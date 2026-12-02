"""textwrap (tier 2): dedent and indent, CPython 3.14's code.

Not yet (COMPILER.md, Not yet): wrap, fill, shorten and TextWrapper (CPython splits words with
re, tier 3).
"""

from collections.abc import Callable

__all__ = ["dedent", "indent"]


def dedent(text: str) -> str:
    """text without the whitespace every line begins with (tabs and spaces are not equal);
    lines of whitespace alone become empty."""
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
    """prefix added to the lines of text for which predicate is true (by default, the lines
    that are not whitespace alone)."""
    prefixed_lines: list[str] = []
    for line in text.splitlines(True):
        if (not line.isspace()) if predicate is None else predicate(line):
            prefixed_lines.append(prefix)
        prefixed_lines.append(line)
    return "".join(prefixed_lines)
