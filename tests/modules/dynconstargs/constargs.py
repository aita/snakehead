"""Constants that a call passes to a function without hints, for struct's formats and getattr()'s names: the
function has a copy for each (Const_params)."""

# snakehead: mode=python
import struct

import recs
from recs import PAIR, Other, Reader, down, first
from recs import rows as records

DATA = struct.pack("<hhhh", 1, -2, 3, -4)

total = 0
for a, b in records(DATA, "<hh", 4):
    total += a * b
print(
    total,
    recs.rows(DATA, "<4s", 4),
    recs.rows(DATA, PAIR, 4),
    records(DATA, fmt="<" + "i", size=4),
)
print(
    first(DATA) + 1,
    first(DATA, "<2s") + b"!",
    first(DATA, fmt="<f") > 0,
    down(DATA, "<B", 3),
    down(DATA, "<b", 3),
)

r = Reader(DATA)
(one,) = r.take("<h")
print(one + 1, r.take("<2sH"), r.number("<h"))

o = Other()
print(recs.field(o, "x") + 1, recs.field(o, "name") + "q", o.peek("<HH"), o.peek("<4s"))
try:
    recs.field(o, "missing")
except AttributeError as e:
    print(e)

# computed: the function as it is written
for code in "hHbB":
    print(records(DATA, "<2" + code, 4), end=" ")
print()

# on an Any: found by its name
for x in [Reader(DATA), o, 5]:
    try:
        print(x.take("<hh"))
    except AttributeError as e:
        print(e)

# more formats than a function has copies
print(
    first(DATA, "<h"),
    first(DATA, "<H"),
    first(DATA, "<b"),
    first(DATA, "<B"),
    first(DATA, "<i"),
    first(DATA, "<I"),
    first(DATA, "<q"),
    first(DATA, "<Q"),
    first(DATA, "<?"),
    first(DATA, "<c"),
    first(DATA, "<e"),
    first(DATA, "<3s"),
)

# what is not a format
for bad in ("<y", "<9q"):
    try:
        print(first(DATA, bad))
    except struct.error as e:
        print(e)
try:
    print(first(DATA, "<y"))
except struct.error as e:
    print(e)
try:
    print(first(DATA, "<9q"))
except struct.error as e:
    print(e)


def local(first):
    return first(DATA, "<h")


print(local(lambda d, f: (len(d), f)))
