# SPDX-License-Identifier: MIT AND PSF-2.0
"""CSV parsing and writing.

Snakehead: a dialect is a name or an instance of Dialect (of a class derived from Dialect or
excel: csv.reader(f, MyDialect()), not the class itself). reader() gives lists of strs, with no
QUOTE_NONNUMERIC, QUOTE_STRINGS or QUOTE_NOTNULL (under which CPython gives floats or None: a
csv.Error). writer() has no dialect attribute, and its writerows() takes a list of lists of strs
(write other rows with writerow()). DictReader's rows are dicts of strs: a row with fewer fields
than there are names is a csv.Error unless restval is given (CPython gives None), and so is a row
with more (CPython keeps them under the key None; there is no restkey). DictWriter takes dicts
whose values are all of one of str, int, float and bool. Sniffer.has_header() takes for a number
what float() takes (CPython: complex()).

The behaviour and the messages are CPython 3.14's Modules/_csv.c and Lib/csv.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

import re
from collections.abc import Iterable, Iterator
from io import StringIO
from typing import Protocol

from ._core import (QUOTE_ALL, QUOTE_MINIMAL, QUOTE_NONE, QUOTE_NONNUMERIC, QUOTE_NOTNULL, QUOTE_STRINGS,
                    Dialect, Error, field_size_limit, get_dialect, join_row, list_dialects, make_dialect,
                    register_dialect, unregister_dialect, excel, excel_tab, unix_dialect)
from ._writer import Writer, writer

__all__ = ["Dialect", "DictReader", "DictWriter", "Error", "Reader", "Sniffer", "excel", "excel_tab", "unix_dialect", "QUOTE_ALL", "QUOTE_MINIMAL", "QUOTE_NONE", "QUOTE_NONNUMERIC",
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


class Reader:
    """The rows of the lines of an iterable, as csv.reader() gives them."""

    def __init__(self, lines: Iterable[str], dialect: Dialect) -> None:
        self._lines = iter(lines)
        self._parser = _Parser(dialect)
        self.dialect = dialect
        self.line_num = 0

    def __iter__(self) -> "Reader":
        return self

    def __next__(self) -> list[str]:
        parser = self._parser
        dialect = self.dialect
        parser.reset()
        while True:
            line = next(self._lines, None)
            if line is None:
                if parser.size or parser.state == _IN_QUOTED_FIELD:
                    if dialect.strict:
                        raise Error("unexpected end of data")
                    parser.save()
                    fields = parser.fields
                    parser.reset()
                    return fields
                raise StopIteration
            self.line_num += 1
            if parser.state == _START_RECORD:
                whole = _whole_line(line, dialect)
                if whole is not None:
                    return whole
            for c in line:
                parser.process(c)
            parser.process("")  # the end of the line
            if parser.state == _START_RECORD:
                return parser.fields


def reader(csvfile: Iterable[str], dialect: "str | Dialect" = "excel", *, delimiter: str | None = None,
           quotechar: str | None = "", escapechar: str | None = "", doublequote: bool | None = None,
           skipinitialspace: bool | None = None, lineterminator: str | None = None, quoting: int | None = None,
           strict: bool | None = None) -> Reader:
    """Return an iterator of the rows of the lines of the given iterable."""
    made = make_dialect(dialect, delimiter, quotechar, escapechar, doublequote, skipinitialspace, lineterminator,
                        quoting, strict)
    how = made.quoting
    if how == QUOTE_NONNUMERIC or how == QUOTE_STRINGS or how == QUOTE_NOTNULL:
        # CPython gives a float or None for some fields under these
        raise Error("reading with QUOTE_NONNUMERIC, QUOTE_STRINGS or QUOTE_NOTNULL is not supported: a field is a str")
    return Reader(csvfile, made)


class DictReader:
    """The rows as dicts, keyed by fieldnames or by the first row."""

    def __init__(self, f: Iterable[str], fieldnames: list[str] | None = None, restval: str | None = None,
                 dialect: "str | Dialect" = "excel", *, delimiter: str | None = None,
                 quotechar: str | None = "", escapechar: str | None = "", doublequote: bool | None = None,
                 skipinitialspace: bool | None = None, lineterminator: str | None = None,
                 quoting: int | None = None, strict: bool | None = None) -> None:
        self._fieldnames: list[str] | None = None if fieldnames is None else list(fieldnames)
        self.restval = restval
        self.reader = reader(f, dialect, delimiter=delimiter, quotechar=quotechar, escapechar=escapechar,
                             doublequote=doublequote, skipinitialspace=skipinitialspace,
                             lineterminator=lineterminator, quoting=quoting, strict=strict)
        self.line_num = 0

    @property
    def fieldnames(self) -> list[str] | None:
        if self._fieldnames is None:
            self._fieldnames = next(self.reader, None)
        self.line_num = self.reader.line_num
        return self._fieldnames

    def __iter__(self) -> "DictReader":
        return self

    def __next__(self) -> dict[str, str]:
        if self.line_num == 0:
            _ = self.fieldnames  # read for its effect
        row = next(self.reader)
        self.line_num = self.reader.line_num
        # unlike the basic reader, we prefer not to return blanks
        while not row:
            row = next(self.reader)
        names = self.fieldnames
        assert names is not None
        if len(row) > len(names):
            # CPython keeps the rest as a list under the key None
            raise Error(f"line {self.line_num} has {len(row)} fields, {len(names)} expected: "
                        "a dict of strs keeps no more")
        restval = self.restval
        if len(row) < len(names) and restval is None:
            # CPython gives None for the missing ones
            raise Error(f"line {self.line_num} has {len(row)} fields, {len(names)} expected: pass restval")
        d: dict[str, str] = {}
        for i in range(len(names)):
            if i < len(row):
                d[names[i]] = row[i]
            elif restval is not None:
                d[names[i]] = restval
        return d


def _is_str(value: object) -> bool:
    return isinstance(value, str)


class DictWriter:
    """Writes dicts as CSV rows, in the order of fieldnames."""

    def __init__(self, f: SupportsWrite, fieldnames: list[str], restval: str = "", extrasaction: str = "raise",
                 dialect: "str | Dialect" = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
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


class Sniffer:
    """
    "Sniffs" the format of a CSV file (i.e. delimiter, quotechar)
    Returns a Dialect object.
    """

    def __init__(self) -> None:
        # in case there is more than one possible delimiter
        self.preferred: list[str] = [",", "\t", ";", " ", ":"]

    def sniff(self, sample: str, delimiters: str | None = None) -> Dialect:
        """
        Returns a dialect (or None) corresponding to the sample
        """
        quotechar, doublequote, delimiter, skipinitialspace = self._guess_quote_and_delimiter(sample, delimiters)
        if not delimiter:
            delimiter, skipinitialspace = self._guess_delimiter(sample, delimiters)

        if not delimiter:
            raise Error("Could not determine delimiter")

        dialect = Dialect()
        dialect.lineterminator = "\r\n"
        dialect.quoting = QUOTE_MINIMAL
        dialect.doublequote = doublequote
        dialect.delimiter = delimiter
        # _csv.reader won't accept a quotechar of ''
        dialect.quotechar = quotechar or '"'
        dialect.skipinitialspace = skipinitialspace
        return dialect

    def _guess_quote_and_delimiter(self, data: str, delimiters: str | None) -> tuple[str, bool, str, bool]:
        """
        Looks for text enclosed between two identical quotes
        (the probable quotechar) which are preceded and followed
        by the same character (the probable delimiter).
        For example:
                         ,'some text',
        The quote with the most wins, same with the delimiter.
        If there is no quotechar the delimiter can't be determined
        this way.
        """
        matches: list[re.Match[str]] = []
        delimited = False  # the pattern found has a delimiter
        spaced = False
        for restr in [r'(?P<delim>[^\w\n"\'])(?P<space> ?)(?P<quote>["\']).*?(?P=quote)(?P=delim)',  # ,".*?",
                      r'(?:^|\n)(?P<quote>["\']).*?(?P=quote)(?P<delim>[^\w\n"\'])(?P<space> ?)',  #  ".*?",
                      r'(?P<delim>[^\w\n"\'])(?P<space> ?)(?P<quote>["\']).*?(?P=quote)(?:$|\n)',  # ,".*?"
                      r'(?:^|\n)(?P<quote>["\']).*?(?P=quote)(?:$|\n)']:  #  ".*?" (no delim, no space)
            regexp = re.compile(restr, re.DOTALL | re.MULTILINE)
            matches = list(regexp.finditer(data))
            if matches:
                delimited = "delim" in regexp.groupindex
                spaced = "space" in regexp.groupindex
                break

        if not matches:
            # (quotechar, doublequote, delimiter, skipinitialspace)
            return ("", False, "", False)
        quotes: dict[str, int] = {}
        delims: dict[str, int] = {}
        spaces = 0
        for m in matches:
            key = str(m.group("quote"))
            if key:
                quotes[key] = quotes.get(key, 0) + 1
            if not delimited:
                continue
            key = str(m.group("delim"))
            if key and (delimiters is None or key in delimiters):
                delims[key] = delims.get(key, 0) + 1
            if not spaced:
                continue
            if m.group("space"):
                spaces += 1

        quotechar = _most(quotes)

        skipinitialspace = False
        delim = ""
        if delims:
            delim = _most(delims)
            skipinitialspace = delims[delim] == spaces
            if delim == "\n":  # most likely a file with a single column
                delim = ""

        # if we see an extra quote between delimiters, we've got a
        # double quoted format
        d = re.escape(delim)
        q = quotechar
        dq_regexp = re.compile(rf"(({d})|^)\W*{q}[^{d}\n]*{q}[^{d}\n]*{q}\W*(({d})|$)", re.MULTILINE)

        doublequote = dq_regexp.search(data) is not None

        return (quotechar, doublequote, delim, skipinitialspace)

    def _guess_delimiter(self, data: str, delimiters: str | None) -> tuple[str, bool]:
        """
        The delimiter /should/ occur the same number of times on
        each row. However, due to malformed data, it may not. We don't want
        an all or nothing approach, so we allow for small variations in this
        number.
          1) build a table of the frequency of each character on every line.
          2) build a table of frequencies of this frequency (meta-frequency?),
             e.g.  'x occurred 5 times in 10 rows, 6 times in 1000 rows,
             7 times in 2 rows'
          3) use the mode of the meta-frequency to determine the /expected/
             frequency for that character
          4) find out how often the character actually meets that goal
          5) the character that best meets its goal is the delimiter
        For performance reasons, the data is evaluated in chunks, so it can
        try and evaluate the smallest portion of the data possible, evaluating
        additional chunks as necessary.
        """
        lines = [line for line in data.split("\n") if line]

        ascii = [chr(c) for c in range(127)]  # 7-bit ASCII

        # build frequency tables
        chunk = min(10, len(lines))
        iteration = 0
        frequency: dict[str, dict[int, int]] = {}
        modes: dict[str, tuple[int, int]] = {}
        delims: dict[str, tuple[int, int]] = {}
        start, end = 0, chunk
        while start < len(lines):
            iteration += 1
            for line in lines[start:end]:
                for char in ascii:
                    meta = frequency.setdefault(char, {})
                    # must count even if frequency is 0
                    freq = line.count(char)
                    # value is the mode
                    meta[freq] = meta.get(freq, 0) + 1

            for char in frequency:
                items = list(frequency[char].items())
                if len(items) == 1 and items[0][0] == 0:
                    continue
                # get the mode of the frequencies
                best = 0
                rest = 0
                for i in range(len(items)):
                    if items[i][1] > items[best][1]:
                        best = i
                    rest += items[i][1]
                rest -= items[best][1]
                # adjust the mode - subtract the sum of all
                # other frequencies
                modes[char] = (items[best][0], items[best][1] - rest)

            # build a list of possible delimiters
            total = float(min(chunk * iteration, len(lines)))
            # (rows of consistent data) / (number of rows) = 100%
            consistency = 1.0
            # minimum consistency threshold
            threshold = 0.9
            while len(delims) == 0 and consistency >= threshold:
                for k, v in modes.items():
                    if v[0] > 0 and v[1] > 0:
                        if (v[1] / total) >= consistency and (delimiters is None or k in delimiters):
                            delims[k] = v
                consistency -= 0.01

            if len(delims) == 1:
                delim = list(delims.keys())[0]
                return (delim, lines[0].count(delim) == lines[0].count(delim + " "))

            # analyze another chunk of lines
            start = end
            end += chunk

        if not delims:
            return ("", False)

        # if there's more than one, fall back to a 'preferred' list
        if len(delims) > 1:
            for d in self.preferred:
                if d in delims:
                    return (d, lines[0].count(d) == lines[0].count(d + " "))

        # nothing else indicates a preference, pick the character that
        # dominates(?)
        delim = ""
        most = (0, 0)
        for k, v in delims.items():
            if not delim or v > most or (v == most and k > delim):
                delim = k
                most = v

        return (delim, lines[0].count(delim) == lines[0].count(delim + " "))

    def has_header(self, sample: str) -> bool:
        # Creates a dictionary of types of data in each column. If any
        # column is of a single type (say, integers), *except* for the first
        # row, then the first row is presumed to be labels. If the type
        # can't be determined, it is assumed to be a string in which case
        # the length of the string is the determining factor: if all of the
        # rows except for the first are the same length, it's a header.
        # Finally, a 'vote' is taken at the end for each column, adding or
        # subtracting from the likelihood of the first row being a header.

        rdr = reader(StringIO(sample), self.sniff(sample))

        header = next(rdr)  # assume first row is header

        columns = len(header)
        kinds: dict[int, int | None] = {}  # -1 a number, else the length
        for i in range(columns):
            kinds[i] = None

        checked = 0
        for row in rdr:
            # arbitrary number of rows to check, to keep it sane
            if checked > 20:
                break
            checked += 1

            if len(row) != columns:
                continue  # skip rows that have irregular number of columns

            for col in list(kinds.keys()):
                kind = -1 if _is_number(row[col]) else len(row[col])
                before = kinds[col]
                if before is None:  # add new column type
                    kinds[col] = kind
                elif before != kind:
                    # type is inconsistent, remove column from
                    # consideration
                    del kinds[col]

        # finally, compare results against first row and "vote"
        # on whether it's a header
        votes = 0
        for col, column in kinds.items():
            if column is None:
                votes += 1
            elif column >= 0:  # it's a length
                votes += 1 if len(header[col]) != column else -1
            else:  # attempt typecast
                votes += -1 if _is_number(header[col]) else 1

        return votes > 0


def _is_number(text: str) -> bool:
    # CPython tries complex(), which Snakehead does not have
    try:
        float(text)
    except ValueError:
        return False
    return True


def _most(counts: dict[str, int]) -> str:
    """the key of the largest count, the first of them"""
    found = ""
    largest = 0
    for key, n in counts.items():
        if n > largest:
            found, largest = key, n
    return found
