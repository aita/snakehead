# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""csv.DictWriter called from dynamic code, with values of several types in a row."""

import csv
import io


def write(rows, restval="", extrasaction="raise", quoting=csv.QUOTE_MINIMAL):
    f = io.StringIO()
    w = csv.DictWriter(f, ["a", "b", "c"], restval, extrasaction, quoting=quoting)
    w.writeheader()
    for row in rows:
        w.writerow(row)
    w.writerows(rows)
    return f.getvalue()


rows = [{"a": 1, "b": "x, y"}, {"c": 1.5, "a": None}, {"b": True}, {}]
print(repr(write(rows)))
print(repr(write(rows, restval="-")))
print(repr(write(rows, quoting=csv.QUOTE_NONNUMERIC)))
print(repr(write([{"a": 1, "z": 2}], extrasaction="ignore")))
try:
    write([{"a": 1, "z": 2}])
except ValueError as e:
    print(e)
w = csv.DictWriter(io.StringIO(), ["a"])
print(w.writerow({"a": "xyz"}), getattr(w, "writerow")({"a": 12}), hasattr(w, "writerows"))
w.writerows({"a": i} for i in range(2))
f = io.StringIO()
w = csv.DictWriter(f, iter("ab"), dialect="excel-tab", lineterminator="\n")
print(w.fieldnames, w.writeheader(), w.writerows([{"a": [1], "b": None}, {"b": 10**30}]), repr(f.getvalue()))


class Upper(csv.DictWriter):
    def writerow(self, row):
        return super().writerow({k: str(v).upper() for k, v in row.items()})


f = io.StringIO()
u = Upper(f, fieldnames=["a", "b"])
u.writeheader()
u.writerow({"a": "x", "b": 1.5})
print(repr(f.getvalue()), type(w))
try:
    csv.DictWriter(f, ["a"], extrasaction="other")
except ValueError as e:
    print(e)
