# SPDX-License-Identifier: MIT AND PSF-2.0
"""CSV parsing and writing.

Snakehead: a dialect is named (register_dialect() takes the settings by name; there are no
Dialect classes to derive from, and no Sniffer). reader() is a generator, with no line_num and no
dialect attribute, and gives lists of strs: reading with QUOTE_NONNUMERIC, QUOTE_STRINGS or
QUOTE_NOTNULL, under which CPython gives floats or None, is a csv.Error. writer()'s writerows()
takes a list of lists of strs (write other rows with writerow()). DictReader() is a function that
gives a generator (no fieldnames, line_num or other attribute); a row with fewer fields than
there are names is a csv.Error unless restval is given (CPython gives None), and so is a row with
more (CPython keeps them under the key None). DictWriter takes dicts whose values are all of one
of str, int, float and bool.

The behaviour and the messages are CPython 3.14's Modules/_csv.c and Lib/csv.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

from collections.abc import Iterable, Iterator
from typing import Protocol

from ._core import (QUOTE_ALL, QUOTE_MINIMAL, QUOTE_NONE, QUOTE_NONNUMERIC, QUOTE_NOTNULL, QUOTE_STRINGS,
                    Dialect, Error, field_size_limit, get_dialect, join_row, list_dialects, make_dialect,
                    register_dialect, unregister_dialect)
from ._writer import Writer, writer

__all__ = ["DictReader", "DictWriter", "Error", "QUOTE_ALL", "QUOTE_MINIMAL", "QUOTE_NONE", "QUOTE_NONNUMERIC",
           "QUOTE_NOTNULL", "QUOTE_STRINGS", "SupportsWrite", "Writer", "field_size_limit", "get_dialect",
           "list_dialects", "reader", "register_dialect", "unregister_dialect", "writer"]


class SupportsWrite(Protocol):
    def write(self, s: str, /) -> int: ...


# the states of the reader, as in _csv.c
_START_RECORD, _START_FIELD, _ESCAPED_CHAR, _IN_FIELD = 0, 1, 2, 3
_IN_QUOTED_FIELD, _ESCAPE_IN_QUOTED_FIELD, _QUOTE_IN_QUOTED_FIELD, _EAT_CRNL = 4, 5, 6, 7
_AFTER_ESCAPED_CRNL = 8


class _Parser:
    """the state of one reader, as in _csv.c"""

    def __init__(self, dialect: Dialect) -> None:
        self.dialect = dialect
        self.fields: list[str] = []
        self._chars: list[str] = []
        self.size = 0
        self.state = _START_RECORD

    def reset(self) -> None:
        self.fields = []
        self._chars.clear()
        self.size = 0
        self.state = _START_RECORD

    def _add(self, c: str) -> None:
        if self.size >= field_size_limit():
            raise Error(f"field larger than field limit ({field_size_limit()})")
        self._chars.append(c)
        self.size += 1

    def save(self) -> None:
        self.fields.append("".join(self._chars))
        self._chars.clear()
        self.size = 0

    def process(self, c: str) -> None:
        """one character, or "" at the end of a line"""
        d = self.dialect
        state = self.state
        eol = c == ""
        if state == _START_RECORD:
            if eol:
                return  # an empty line: []
            if c == "\n" or c == "\r":
                self.state = _EAT_CRNL
                return
            state = _START_FIELD
            self.state = state
        if state == _START_FIELD:
            if c == "\n" or c == "\r" or eol:
                self.save()
                self.state = _START_RECORD if eol else _EAT_CRNL
            elif c == d.quotechar and d.quoting != QUOTE_NONE:
                self.state = _IN_QUOTED_FIELD
            elif c == d.escapechar:
                self.state = _ESCAPED_CHAR
            elif c == " " and d.skipinitialspace:
                pass
            elif c == d.delimiter:
                self.save()
            else:
                self._add(c)
                self.state = _IN_FIELD
            return
        if state == _ESCAPED_CHAR:
            if c == "\n" or c == "\r":
                self._add(c)
                self.state = _AFTER_ESCAPED_CRNL
                return
            self._add("\n" if eol else c)
            self.state = _IN_FIELD
            return
        if state == _AFTER_ESCAPED_CRNL:
            if eol:
                return
            state = _IN_FIELD
        if state == _IN_FIELD:
            if c == "\n" or c == "\r" or eol:
                self.save()
                self.state = _START_RECORD if eol else _EAT_CRNL
            elif c == d.escapechar:
                self.state = _ESCAPED_CHAR
            elif c == d.delimiter:
                self.save()
                self.state = _START_FIELD
            else:
                self._add(c)
        elif state == _IN_QUOTED_FIELD:
            if eol:
                pass
            elif c == d.escapechar:
                self.state = _ESCAPE_IN_QUOTED_FIELD
            elif c == d.quotechar and d.quoting != QUOTE_NONE:
                self.state = _QUOTE_IN_QUOTED_FIELD if d.doublequote else _IN_FIELD
            else:
                self._add(c)
        elif state == _ESCAPE_IN_QUOTED_FIELD:
            self._add("\n" if eol else c)
            self.state = _IN_QUOTED_FIELD
        elif state == _QUOTE_IN_QUOTED_FIELD:
            if d.quoting != QUOTE_NONE and c == d.quotechar:
                self._add(c)
                self.state = _IN_QUOTED_FIELD
            elif c == d.delimiter:
                self.save()
                self.state = _START_FIELD
            elif c == "\n" or c == "\r" or eol:
                self.save()
                self.state = _START_RECORD if eol else _EAT_CRNL
            elif not d.strict:
                self._add(c)
                self.state = _IN_FIELD
            else:
                raise Error(f"'{d.delimiter}' expected after '{d.quotechar}'")
        elif state == _EAT_CRNL:
            if c == "\n" or c == "\r":
                pass
            elif eol:
                self.state = _START_RECORD
            else:
                raise Error("new-line character seen in unquoted field - do you need to open the file with "
                            "newline=''?")


def _whole_line(line: str, d: Dialect) -> list[str] | None:
    """The fields of a line that is a row by itself and needs no state machine: no escape, each
    quote around a whole field. None for any other line (the parser then reads it)."""
    n = len(line)
    if n > 0 and line[n - 1] == "\n":
        n -= 1
        if n > 0 and line[n - 1] == "\r":
            n -= 1
    elif n > 0 and line[n - 1] == "\r":
        n -= 1
    body = line[:n]
    if not body or d.skipinitialspace or "\n" in body or "\r" in body or n > field_size_limit():
        return None
    escape = d.escapechar
    if escape is not None and escape in body:
        return None
    quote = d.quotechar
    delimiter = d.delimiter
    if quote is None or d.quoting == QUOTE_NONE or quote not in body:
        return body.split(delimiter)
    fields: list[str] = []
    at = 0
    pair = quote + quote
    double = d.doublequote
    while True:
        if at < n and body[at] == quote:
            # a quoted field: up to a quote that is not doubled
            start = at + 1
            end = body.find(quote, start)
            doubled = False
            while double and 0 <= end < n - 1 and body[end + 1] == quote:
                doubled = True
                end = body.find(quote, end + 2)
            if end < 0 or (end + 1 < n and body[end + 1] != delimiter):
                return None
            text = body[start:end]
            fields.append(text.replace(pair, quote) if doubled else text)
            at = end + 1
        else:
            end = body.find(delimiter, at)
            if end < 0:
                end = n
            fields.append(body[at:end])
            at = end
        if at >= n:
            return fields
        at += 1  # the delimiter


def _rows(lines: Iterable[str], parser: _Parser) -> Iterator[list[str]]:
    dialect = parser.dialect
    for line in lines:
        if parser.state == _START_RECORD:
            fields = _whole_line(line, dialect)
            if fields is not None:
                yield fields
                continue
        for c in line:
            parser.process(c)
        parser.process("")  # the end of the line
        if parser.state == _START_RECORD:
            yield parser.fields
            parser.reset()
    if parser.size or parser.state == _IN_QUOTED_FIELD:
        if parser.dialect.strict:
            raise Error("unexpected end of data")
        parser.save()
        yield parser.fields


def reader(csvfile: Iterable[str], dialect: str = "excel", *, delimiter: str | None = None,
           quotechar: str | None = "", escapechar: str | None = "", doublequote: bool | None = None,
           skipinitialspace: bool | None = None, lineterminator: str | None = None, quoting: int | None = None,
           strict: bool | None = None) -> Iterator[list[str]]:
    """Return an iterator of the rows of the lines of the given iterable."""
    made = make_dialect(dialect, delimiter, quotechar, escapechar, doublequote, skipinitialspace, lineterminator,
                        quoting, strict)
    how = made.quoting
    if how == QUOTE_NONNUMERIC or how == QUOTE_STRINGS or how == QUOTE_NOTNULL:
        # CPython gives a float or None for some fields under these
        raise Error("reading with QUOTE_NONNUMERIC, QUOTE_STRINGS or QUOTE_NOTNULL is not supported: a field is a str")
    return _rows(csvfile, _Parser(made))


def DictReader(f: Iterable[str], fieldnames: list[str] | None = None, restval: str | None = None,
               dialect: str = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
               escapechar: str | None = "", doublequote: bool | None = None, skipinitialspace: bool | None = None,
               lineterminator: str | None = None, quoting: int | None = None,
               strict: bool | None = None) -> Iterator[dict[str, str]]:
    """An iterator of the rows as dicts, keyed by fieldnames or by the first row."""
    rows = reader(f, dialect, delimiter=delimiter, quotechar=quotechar, escapechar=escapechar,
                  doublequote=doublequote, skipinitialspace=skipinitialspace, lineterminator=lineterminator,
                  quoting=quoting, strict=strict)
    return _dict_rows(rows, [] if fieldnames is None else list(fieldnames), fieldnames is not None, restval)


def _dict_rows(rows: Iterator[list[str]], names: list[str], named: bool,
               restval: str | None) -> Iterator[dict[str, str]]:
    number = 0
    for row in rows:
        number += 1
        if not named:
            names = row
            named = True
        elif row:  # unlike the basic reader, we prefer not to return blanks
            if len(row) > len(names):
                # CPython keeps the rest as a list under the key None
                raise Error(f"row {number} has {len(row)} fields, {len(names)} expected: a dict of strs keeps no more")
            if len(row) < len(names) and restval is None:
                # CPython gives None for the missing ones
                raise Error(f"row {number} has {len(row)} fields, {len(names)} expected: pass restval")
            d: dict[str, str] = {}
            for i in range(len(names)):
                if i < len(row):
                    d[names[i]] = row[i]
                elif restval is not None:
                    d[names[i]] = restval
            yield d


def _is_str(value: object) -> bool:
    return isinstance(value, str)


class DictWriter:
    """Writes dicts as CSV rows, in the order of fieldnames."""

    def __init__(self, f: SupportsWrite, fieldnames: list[str], restval: str = "", extrasaction: str = "raise",
                 dialect: str = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
                 escapechar: str | None = "", doublequote: bool | None = None,
                 skipinitialspace: bool | None = None, lineterminator: str | None = None,
                 quoting: int | None = None, strict: bool | None = None) -> None:
        self.fieldnames = list(fieldnames)
        self.restval = restval
        action = extrasaction.lower()
        if action != "raise" and action != "ignore":
            raise ValueError(f"extrasaction ({action}) must be 'raise' or 'ignore'")
        self.extrasaction = action
        self._file = f
        self._dialect = make_dialect(dialect, delimiter, quotechar, escapechar, doublequote, skipinitialspace,
                                     lineterminator, quoting, strict)

    def writeheader(self) -> int:
        header: dict[str, str] = {}
        for name in self.fieldnames:
            header[name] = name
        return self.writerow(header)

    def writerow[V: (str, int, float, bool)](self, rowdict: dict[str, V]) -> int:
        if self.extrasaction == "raise":
            wrong = [repr(k) for k in rowdict if k not in self.fieldnames]
            if wrong:
                raise ValueError("dict contains fields not in fieldnames: " + ", ".join(wrong))
        how = self._dialect.quoting
        fields: list[str] = []
        quoted: list[bool] = []
        nulls: list[bool] = []
        for name in self.fieldnames:
            is_str = True
            text = self.restval
            if name in rowdict:
                value = rowdict[name]
                text = str(value)
                is_str = _is_str(value)
            if how == QUOTE_ALL or how == QUOTE_NOTNULL:
                wrap = True
            elif how == QUOTE_NONNUMERIC or how == QUOTE_STRINGS:
                wrap = is_str
            else:
                wrap = False
            fields.append(text)
            quoted.append(wrap)
            nulls.append(False)
        return self._file.write(join_row(fields, quoted, nulls, self._dialect))

    def writerows[V: (str, int, float, bool)](self, rowdicts: list[dict[str, V]]) -> None:
        for d in rowdicts:
            self.writerow(d)
