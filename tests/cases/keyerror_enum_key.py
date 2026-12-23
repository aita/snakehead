"""The KeyError of a key that is an enum member or a bool, alone, in a frozenset or in a tuple; sets
made of a list of enum members."""

from enum import Enum, IntEnum


class Col(Enum):
    R = 1
    G = 2


class N(IntEnum):
    A = 3


de: dict[Col, int] = {}
dn: dict[N, int] = {}
db: dict[bool, int] = {}
df: dict[frozenset[Col], int] = {}
dt: dict[tuple[Col, bool], int] = {}
sc: set[Col] = set()
ds: dict[str, int] = {}
for i in range(12):
    try:
        if i == 0:
            print(de[Col.G])
        elif i == 1:
            print(dn[N.A])
        elif i == 2:
            print(db[True])
        elif i == 3:
            print(df[frozenset([Col.G])])
        elif i == 4:
            print(dt[(Col.R, False)])
        elif i == 5:
            sc.remove(Col.R)
        elif i == 6:
            print(de.pop(Col.R))
        elif i == 7:
            del de[Col.R]
        elif i == 8:
            de[Col.G] += 1
        elif i == 9:
            print(ds["a"])
        elif i == 10:
            del db[False]
        else:
            print(db.pop(True))
    except KeyError as e:
        print(i, e, repr(e))

fs = frozenset([Col.G])
s2 = {Col.R}
t = frozenset({Col.G})
print(len(s2), fs == t, Col.G in fs, len(fs))
print(len({fs, t}), set([Col.G]) == {Col.G})
