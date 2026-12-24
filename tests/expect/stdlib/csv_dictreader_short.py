# expect: line 3 has 2 fields, 3 expected: pass restval
# A short row without restval: CPython gives None for what is missing, which a dict of strs cannot hold.
import csv

for row in csv.DictReader(["a,b,c", "1,2,3", "4,5"]):
    print(row)
