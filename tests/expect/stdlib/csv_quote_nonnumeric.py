# expect: reading with QUOTE_NONNUMERIC, QUOTE_STRINGS or QUOTE_NOTNULL is not supported
# CPython converts unquoted fields to float (or None) under these; a dialect's quoting is checked too.
import csv

csv.register_dialect("numbers", quoting=csv.QUOTE_NONNUMERIC)
for row in csv.reader(['"a",1'], "numbers"):
    print(row)
