# expect: line 2 has 3 fields, 2 expected: a dict of strs keeps no more
# CPython keeps the fields past the names as a list under the key None.
import csv

for row in csv.DictReader(["a,b", "1,2,3"]):
    print(row)
