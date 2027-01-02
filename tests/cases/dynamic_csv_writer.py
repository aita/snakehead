# snakehead: mode=python
"""csv.writer and DictWriter given rows of values of any types."""
import csv, io
b = io.StringIO(); w = csv.writer(b)
def row(x): w.writerow(x)
row(["a", 1, None, 2.5, 'q"x']); row((1, 2)); print(repr(b.getvalue()))
import csv, io
b = io.StringIO(); w = csv.writer(b, delimiter=";")
w.writerows([[1, 2], ("x", "y z")]); w.writerow(range(3)); w.writerow(str(i) for i in [1, 2]); print(repr(b.getvalue()))
import csv, io
b = io.StringIO(); w = csv.DictWriter(b, fieldnames=["a", "b"], extrasaction="ignore"); w.writeheader(); w.writerow({"a": 1, "b": None}); w.writerows([{"a": 2, "b": "x", "c": 0}]); print(repr(b.getvalue()))
def rd(t): return [dict(r) for r in csv.DictReader(io.StringIO(t))], list(csv.reader(t.splitlines()))
print(rd("a,b\n1,2\n"), rd("x\n"))
try: csv.DictWriter(io.StringIO(), ["a"]).writerow({"a": 1, "z": 2})
except ValueError as e: print(e)
b = io.StringIO(); w = csv.writer(b, quoting=csv.QUOTE_NONNUMERIC, lineterminator="\n"); w.writerows([[1, "a", 2.5, None, True]]); print(repr(b.getvalue()))
r = csv.DictReader(["a,b", "", "1", "1,2,3,4"], restkey="more"); print(r.fieldnames, list(r), r.line_num)
print(list(csv.DictReader(["x;y"], fieldnames=("p", "q", "r"), delimiter=";", restval=0)))
