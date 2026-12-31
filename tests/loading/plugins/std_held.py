"""Lists that typed code of the library holds: the same list for the module, which may change it."""
import csv
import os

reader = csv.DictReader(["a,b", "1,2"])
names = reader.fieldnames
print(names, len(names), names[0], names[-1], names[1:], names is reader.fieldnames, names == ["a", "b"], "b" in names)
names.append("c")
print(reader.fieldnames, [n for n in reader.fieldnames])
names[2] = "d"
names.insert(0, "z")
del names[0]
print(reader.fieldnames, names.index("d"), names.pop(), next(reader))
names[:] = ["x", "y"]
names.sort(reverse=True)
print(reader.fieldnames, sorted(names), names + ["w"], names * 2, repr(names))
both = {"names": names}
both["names"].reverse()
print(reader.fieldnames, both["names"] is names)
names.clear()
print(reader.fieldnames, bool(names))
rows = list(csv.reader(["1,2", "3,4"]))
rows[0].append("5")
print(rows, [int(x) for row in rows for x in row])
print(isinstance(os.listdir("."), list), type(names).__name__)
