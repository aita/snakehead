# csv: reading lines and writing rows under the dialects and settings, against CPython.
import csv


class Out:
    def __init__(self) -> None:
        self.parts: list[str] = []

    def write(self, s: str) -> int:
        self.parts.append(s)
        return len(s)


LINES = ["a,b,c", 'x,"y,z","q""r"', "", "1,,3\r\n", ' sp, "quoted"', 'open,"multi', 'line",end', "a\\,b,c",
         "tab\there", 'bad"quote,x', '"after"x,y']


def read() -> None:
    for row in csv.reader(LINES):
        print(row)
    r = csv.reader(LINES, skipinitialspace=True, escapechar="\\")
    print(next(r))
    for row in r:
        print(row)
    for row in csv.reader(["a\tb\t'c d'"], delimiter="\t", quotechar="'"):
        print(row)
    for row in csv.reader(["a|b"], "unix", delimiter="|"):
        print(row)
    print(list(csv.reader(['a,"b'])), list(csv.reader(["a,b"], quoting=csv.QUOTE_NONE)))
    for bad in [['"a"b'], ['"abc']]:
        try:
            print(list(csv.reader(bad, strict=True)))
        except csv.Error as e:
            print(e)


def write() -> None:
    out = Out()
    w = csv.writer(out)
    w.writerow(["a", "b,c", 'd"e', "f\ng", ""])
    w.writerow(["x", 1, 2.5, None, True])
    w.writerow(("t", 2))
    mixed: list[object] = ["Alice", 30]
    w.writerow(mixed)
    w.writerow([""])
    w.writerow([])
    table: list[list[str]] = [["1", "2"], ["3", " 4 "]]
    w.writerows(table)
    for quoting in (csv.QUOTE_ALL, csv.QUOTE_NONNUMERIC, csv.QUOTE_STRINGS, csv.QUOTE_NOTNULL):
        csv.writer(out, quoting=quoting, lineterminator=";").writerow(["s", 1, 2.0, None])
    csv.writer(out, quoting=csv.QUOTE_NONE, escapechar="\\").writerow(["a,b", 'c"d'])
    csv.writer(out, "excel-tab").writerow(["a\tb", "c"])
    csv.writer(out, "unix").writerow(["a", "b"])
    csv.writer(out, doublequote=False, escapechar="!").writerow(['q"q'])
    for part in out.parts:
        print(repr(part))
    try:
        csv.writer(out, quoting=csv.QUOTE_NONE).writerow(["a,b"])
    except csv.Error as e:
        print(e)


def dicts() -> None:
    reader = csv.DictReader(["name,age,city", "ann,31,x", "", "bob,7", "cid,1,y,extra"], restval="?")
    print(next(reader))
    for row in reader:
        print(row["name"], row["age"], repr(row["city"]))
    out = Out()
    w = csv.DictWriter(out, ["name", "age"])
    w.writeheader()
    w.writerow({"name": "ann", "age": "31"})
    w.writerows([{"name": "b,c"}, {"age": "2", "name": "d"}])
    try:
        w.writerow({"nom": "x"})
    except ValueError as e:
        print(e)
    n = csv.DictWriter(out, ["k", "v"], restval="-", extrasaction="ignore", quoting=csv.QUOTE_NONNUMERIC)
    n.writerow({"k": 1, "v": 2, "w": 3})
    print(out.parts)


read()
write()
dicts()
csv.register_dialect("pipes", delimiter="|", quoting=csv.QUOTE_ALL)
print(sorted(csv.list_dialects()), list(csv.reader(['|a|'], "pipes")))
csv.unregister_dialect("pipes")
for name in ["pipes", "nope"]:
    try:
        csv.reader([], name)
    except csv.Error as e:
        print(e)
for n in [0, 1]:
    try:
        csv.reader([], delimiter=",,") if n == 0 else csv.reader([], delimiter='"')
    except (TypeError, ValueError) as e:
        print(type(e).__name__, e)
print(csv.field_size_limit())
