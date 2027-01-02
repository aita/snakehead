# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Classes of the program with the names of the standard library's, whose attributes the program assigns: the others keep theirs.
import csv


class excel:
    delimiter = ","


class Dialect:
    quoting = 1
    strict = False


excel.delimiter = "|"
Dialect.quoting = 3
Dialect.strict = True
print(excel.delimiter, csv.excel.delimiter, csv.excel().delimiter)
print(Dialect.quoting, Dialect.strict, csv.excel.quoting, csv.excel().quoting)
