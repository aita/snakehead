# SPDX-License-Identifier: MIT AND PSF-2.0
"""csv's dialects and the formatting of one row (CPython's Modules/_csv.c).

Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

from typing import Final

__all__ = ["Error", "QUOTE_ALL", "QUOTE_MINIMAL", "QUOTE_NONE", "QUOTE_NONNUMERIC", "QUOTE_NOTNULL",
           "QUOTE_STRINGS", "Dialect", "field_size_limit", "get_dialect", "join_row", "join_strs", "list_dialects",
           "make_dialect", "register_dialect", "unregister_dialect"]

QUOTE_MINIMAL: Final = 0
QUOTE_ALL: Final = 1
QUOTE_NONNUMERIC: Final = 2
QUOTE_NONE: Final = 3
QUOTE_STRINGS: Final = 4
QUOTE_NOTNULL: Final = 5


class Error(Exception):
    pass


class Dialect:
    """A dialect's settings. quotechar and escapechar are None where there is none."""

    def __init__(self, delimiter: str, quotechar: str | None, escapechar: str | None, doublequote: bool,
                 skipinitialspace: bool, lineterminator: str, quoting: int, strict: bool) -> None:
        self.delimiter = delimiter
        self.quotechar = quotechar
        self.escapechar = escapechar
        self.doublequote = doublequote
        self.skipinitialspace = skipinitialspace
        self.lineterminator = lineterminator
        self.quoting = quoting
        self.strict = strict


_dialects: dict[str, Dialect] = {
    "excel": Dialect(",", '"', None, True, False, "\r\n", 0, False),
    "excel-tab": Dialect("\t", '"', None, True, False, "\r\n", 0, False),
    "unix": Dialect(",", '"', None, True, False, "\n", 1, False),
}


def get_dialect(name: str) -> Dialect:
    if name not in _dialects:
        raise Error("unknown dialect")
    return _dialects[name]


def _one_char(name: str, c: str, nullable: str) -> str:
    if len(c) != 1:
        raise TypeError(f'"{name}" must be a unicode character{nullable}, not a string of length {len(c)}')
    return c


def make_dialect(dialect: str, delimiter: str | None, quotechar: str | None, escapechar: str | None,
                 doublequote: bool | None, skipinitialspace: bool | None, lineterminator: str | None,
                 quoting: int | None, strict: bool | None) -> Dialect:
    """the named dialect with the settings given, checked as CPython checks them. quotechar and
    escapechar are "" where the dialect's is meant, None for none."""
    base = get_dialect(dialect)
    d = base.delimiter if delimiter is None else _one_char("delimiter", delimiter, "")
    q = base.quotechar
    if quotechar is None:
        q = None
    elif quotechar != "":
        q = _one_char("quotechar", quotechar, " or None")
    e = base.escapechar
    if escapechar is None:
        e = None
    elif escapechar != "":
        e = _one_char("escapechar", escapechar, " or None")
    term = base.lineterminator if lineterminator is None else lineterminator
    how = base.quoting if quoting is None else quoting
    skip = base.skipinitialspace if skipinitialspace is None else skipinitialspace
    if how < 0 or how > 5:
        raise TypeError('bad "quoting" value')
    if quotechar is None and quoting is None:
        how = QUOTE_NONE
    if how != QUOTE_NONE and q is None:
        raise TypeError("quotechar must be set if quoting enabled")
    _check_char("delimiter", d, term, True)
    if e is not None:
        _check_char("escapechar", e, term, not skip)
    if q is not None:
        _check_char("quotechar", q, term, not skip)
    if e is not None and d == e:
        raise ValueError("bad delimiter or escapechar value")
    if q is not None and d == q:
        raise ValueError("bad delimiter or quotechar value")
    if q is not None and e is not None and e == q:
        raise ValueError("bad escapechar or quotechar value")
    return Dialect(d, q, e, base.doublequote if doublequote is None else doublequote, skip, term, how,
                   base.strict if strict is None else strict)


def _check_char(name: str, c: str, terminator: str, allow_space: bool) -> None:
    if c == "\r" or c == "\n" or (c == " " and not allow_space):
        raise ValueError(f"bad {name} value")
    if c in terminator:
        raise ValueError(f"bad {name} or lineterminator value")


def register_dialect(name: str, dialect: str = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
                     escapechar: str | None = "", doublequote: bool | None = None,
                     skipinitialspace: bool | None = None, lineterminator: str | None = None,
                     quoting: int | None = None, strict: bool | None = None) -> None:
    """Create a mapping from a string name to a CSV dialect."""
    _dialects[name] = make_dialect(dialect, delimiter, quotechar, escapechar, doublequote, skipinitialspace,
                                   lineterminator, quoting, strict)


def unregister_dialect(name: str) -> None:
    """Delete the name/dialect mapping associated with a string name."""
    if name not in _dialects:
        raise Error("unknown dialect")
    del _dialects[name]


def list_dialects() -> list[str]:
    """Return a list of all known dialect names."""
    return list(_dialects)


_limit: list[int] = [131072]


def field_size_limit(new_limit: int | None = None) -> int:
    """Sets an upper limit on parsed fields."""
    old = _limit[0]
    if new_limit is not None:
        _limit[0] = new_limit
    return old


def join_strs(row: list[str], d: Dialect) -> str:
    """the line of a row of strs"""
    how = d.quoting
    wrap = how == QUOTE_ALL or how == QUOTE_NONNUMERIC or how == QUOTE_STRINGS or how == QUOTE_NOTNULL
    n = len(row)
    return join_row(row, [wrap] * n, [False] * n, d)


def join_row(fields: list[str], quoted: list[bool], nulls: list[bool], d: Dialect) -> str:
    """the line of a row: each field's text, whether the quoting asks for quotes around it, and
    whether it was None"""
    out: list[str] = []
    delimiter = d.delimiter
    quote = d.quotechar
    escape = d.escapechar
    terminator = d.lineterminator
    for i in range(len(fields)):
        field = fields[i]
        wrap = quoted[i]
        if not field and delimiter == " " and d.skipinitialspace:
            if d.quoting == QUOTE_NONE or (nulls[i] and (d.quoting == QUOTE_STRINGS or d.quoting == QUOTE_NOTNULL)):
                raise Error("empty field must be quoted if delimiter is a space and skipinitialspace is true")
            wrap = True
        special = (delimiter in field or "\n" in field or "\r" in field
                   or (quote is not None and quote in field) or (escape is not None and escape in field))
        if not special and terminator != "\r\n" and terminator != "\n":
            for c in terminator:
                if c in field:
                    special = True
        if special:
            # quotes alone to double, or nothing to escape: no walk through the field
            simple = (d.quoting != QUOTE_NONE and (escape is None or escape not in field)
                      and (quote is None or d.doublequote or quote not in field))
            if simple:
                if quote is not None and quote in field:
                    field = field.replace(quote, quote + quote)
                wrap = True
            else:
                chars: list[str] = []
                for c in field:
                    if (c == delimiter or c == escape or c == quote or c == "\n" or c == "\r" or c in terminator):
                        want_escape = False
                        if d.quoting == QUOTE_NONE:
                            want_escape = True
                        else:
                            if c == quote:
                                if d.doublequote:
                                    chars.append(c)
                                else:
                                    want_escape = True
                            elif c == escape:
                                want_escape = True
                            if not want_escape:
                                wrap = True
                        if want_escape:
                            if escape is None:
                                raise Error("need to escape, but no escapechar set")
                            chars.append(escape)
                    chars.append(c)
                field = "".join(chars)
        if wrap and quote is not None:
            field = quote + field + quote
        out.append(field)
    line = delimiter.join(out)
    # a row of one empty field would read back as an empty line
    if len(fields) > 0 and not line:
        if d.quoting == QUOTE_NONE or (
                nulls[len(nulls) - 1] and (d.quoting == QUOTE_STRINGS or d.quoting == QUOTE_NOTNULL)):
            raise Error("single empty field record must be quoted")
        if quote is not None:
            line = quote + quote
    return line + terminator
