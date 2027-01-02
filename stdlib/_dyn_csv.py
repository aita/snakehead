# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""csv for dynamic code: writer and DictWriter, whose rows are any iterables of values of any types,
and DictReader, whose rows may hold None and what a row has too much
(compiler/ocaml/src/syntax/twins.ml).

DictReader and DictWriter are adapted from CPython 3.14's Lib/csv.py. Copyright (c) 2001 Python Software Foundation; All Rights
Reserved. Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this
repository). Changes: the formatting parameters are written out.
"""

import csv


class _writer:
    def __init__(self, made):
        self._snk_made = made

    def writerow(self, row, /):
        """Construct and write a CSV record from an iterable of fields."""
        return self._snk_made.writerow(row)

    def writerows(self, rows, /):
        """Construct and write a series of iterables to a csv file."""
        for row in rows:
            self._snk_made.writerow(row)


def writer(f, /, dialect: "str | csv.Dialect" = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
           escapechar: str | None = "", doublequote: bool | None = None, skipinitialspace: bool | None = None,
           lineterminator: str | None = None, quoting: int | None = None, strict: bool | None = None):
    """Return a writer object that writes rows of data to f."""
    return _writer(csv.writer(f, dialect, delimiter=delimiter, quotechar=quotechar, escapechar=escapechar, doublequote=doublequote,
                              skipinitialspace=skipinitialspace, lineterminator=lineterminator, quoting=quoting, strict=strict))


class DictReader:
    def __init__(self, f, fieldnames=None, restkey=None, restval=None, dialect: "str | csv.Dialect" = "excel", *,
                 delimiter: str | None = None, quotechar: str | None = "", escapechar: str | None = "",
                 doublequote: bool | None = None, skipinitialspace: bool | None = None,
                 lineterminator: str | None = None, quoting: int | None = None, strict: bool | None = None):
        if fieldnames is not None and not isinstance(fieldnames, (list, tuple)):
            fieldnames = list(fieldnames)
        self._fieldnames = fieldnames   # list of keys for the dict
        self.restkey = restkey          # key to catch long rows
        self.restval = restval          # default value for short rows
        self.reader = csv.reader(f, dialect, delimiter=delimiter, quotechar=quotechar, escapechar=escapechar, doublequote=doublequote,
                                 skipinitialspace=skipinitialspace, lineterminator=lineterminator, quoting=quoting, strict=strict)
        self.line_num = 0

    def __iter__(self):
        return self

    @property
    def fieldnames(self):
        if self._fieldnames is None:
            try:
                self._fieldnames = next(self.reader)
            except StopIteration:
                pass
        self.line_num = self.reader.line_num
        return self._fieldnames

    @fieldnames.setter
    def fieldnames(self, value):
        self._fieldnames = value

    def __next__(self):
        if self.line_num == 0:
            # Used only for its side effect.
            self.fieldnames
        row = next(self.reader)
        self.line_num = self.reader.line_num

        # unlike the basic reader, we prefer not to return blanks,
        # because we will typically wind up with a dict full of None
        # values
        while not row:
            row = next(self.reader)
        names = self.fieldnames
        d = dict(zip(names, row))
        lf = len(names)
        lr = len(row)
        if lf < lr:
            d[self.restkey] = row[lf:]
        elif lf > lr:
            for key in names[lr:]:
                d[key] = self.restval
        return d


class DictWriter:
    def __init__(self, f, fieldnames, restval="", extrasaction="raise", dialect: "str | csv.Dialect" = "excel", *,
                 delimiter: str | None = None, quotechar: str | None = "", escapechar: str | None = "",
                 doublequote: bool | None = None, skipinitialspace: bool | None = None,
                 lineterminator: str | None = None, quoting: int | None = None, strict: bool | None = None):
        if fieldnames is not None and not isinstance(fieldnames, (list, tuple)):
            fieldnames = list(fieldnames)
        self.fieldnames = fieldnames    # list of keys for the dict
        self.restval = restval          # for writing short dicts
        extrasaction = extrasaction.lower()
        if extrasaction not in ("raise", "ignore"):
            raise ValueError("extrasaction (%s) must be 'raise' or 'ignore'" % extrasaction)
        self.extrasaction = extrasaction
        self.writer = writer(f, dialect, delimiter=delimiter, quotechar=quotechar, escapechar=escapechar, doublequote=doublequote,
                             skipinitialspace=skipinitialspace, lineterminator=lineterminator, quoting=quoting, strict=strict)

    def writeheader(self):
        return self.writerow(dict(zip(self.fieldnames, self.fieldnames)))   # (a class below may have its own)

    def _dict_to_list(self, rowdict):
        if self.extrasaction == "raise":
            wrong_fields = [repr(x) for x in rowdict if x not in self.fieldnames]
            if wrong_fields:
                raise ValueError("dict contains fields not in fieldnames: " + ", ".join(wrong_fields))
        return [rowdict.get(key, self.restval) for key in self.fieldnames]

    def writerow(self, rowdict):
        return self.writer.writerow(self._dict_to_list(rowdict))

    def writerows(self, rowdicts):
        return self.writer.writerows(map(self._dict_to_list, rowdicts))   # (past a writerow() of a class below, as CPython's)
