# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""csv.writer: dynamic code, so that a row may hold values of several types.

Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: written in the Snakehead subset.
"""

from typing import Any

from ._core import Dialect, Error, join_row, join_strs, make_dialect

__all__ = ["Writer", "writer"]


class Writer:
    """Writes CSV rows to an object with write()."""

    def __init__(self, f: Any, dialect: Dialect) -> None:
        self._snk_file = f
        self._snk_dialect = dialect

    def writerow(self, row: Any) -> Any:
        """Construct and write a CSV record from an iterable of fields."""
        how = self._snk_dialect.quoting
        fields: list[str] = []
        if how == 0 or how == 1 or how == 3:
            # (these quotings ask nothing of a value's type)
            for value in row:
                fields.append(value if isinstance(value, str) else "" if value is None else str(value))
            return self._snk_file.write(join_strs(fields, self._snk_dialect))
        quoted: list[bool] = []
        nulls: list[bool] = []
        for value in row:
            null = value is None
            text = "" if null else str(value)
            if how == 2:
                wrap = not isinstance(value, (int, float))
            elif how == 4:
                wrap = isinstance(value, str)
            elif how == 5:
                wrap = not null
            else:
                wrap = False
            fields.append(text)
            quoted.append(wrap)
            nulls.append(null)
        return self._snk_file.write(join_row(fields, quoted, nulls, self._snk_dialect))

    def writerows(self, rows: list[list[str]]) -> None:
        """Write a list of rows of strs (a row of other values: writerow())."""
        write = self._snk_file.write
        dialect = self._snk_dialect
        for row in rows:
            write(join_strs(row, dialect))


def writer(f: Any, dialect: "str | Dialect" = "excel", *, delimiter: str | None = None, quotechar: str | None = "",
           escapechar: str | None = "", doublequote: bool | None = None, skipinitialspace: bool | None = None,
           lineterminator: str | None = None, quoting: int | None = None, strict: bool | None = None) -> Writer:
    """Return a writer object that writes rows of data to f."""
    return Writer(f, make_dialect(dialect, delimiter, quotechar, escapechar, doublequote, skipinitialspace,
                                  lineterminator, quoting, strict))
