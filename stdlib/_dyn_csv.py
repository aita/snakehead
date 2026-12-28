# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""csv.DictWriter for dynamic code: rows whose values are of any types (compiler/ocaml/src/syntax/twins.ml).

Adapted from CPython 3.14's Lib/csv.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: the writer's settings are named one by one; the keys that are no fieldnames are told in the row's order.
"""

from csv import writer


class DictWriter:
    """Writes dicts as CSV rows, in the order of fieldnames."""

    def __init__(self, f, fieldnames, restval="", extrasaction="raise", dialect="excel", *, delimiter=None, quotechar="", escapechar="",
                 doublequote=None, skipinitialspace=None, lineterminator=None, quoting=None, strict=None):
        if fieldnames is not None and iter(fieldnames) is fieldnames:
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
        header = dict(zip(self.fieldnames, self.fieldnames))
        return self.writerow(header)

    def _dict_to_list(self, rowdict):
        if self.extrasaction == "raise":
            wrong_fields = [k for k in rowdict.keys() if k not in self.fieldnames]
            if wrong_fields:
                raise ValueError("dict contains fields not in fieldnames: " + ", ".join([repr(x) for x in wrong_fields]))
        return [rowdict.get(key, self.restval) for key in self.fieldnames]

    def writerow(self, rowdict):
        return self.writer.writerow(self._dict_to_list(rowdict))

    def writerows(self, rowdicts):
        for rowdict in rowdicts:
            self.writer.writerow(self._dict_to_list(rowdict))
