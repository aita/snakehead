# SPDX-License-Identifier: MIT
# snakehead: dynamic
# setattr() with a computed name may store any name: a standard class's own calls of its private methods, on an object of a class
# below it, still reach them, and what the program stores by such a name is a member of its own (Types.own_value_over)
import datetime
import decimal
import io
import json
import pathlib
import random
from collections import Counter, OrderedDict, defaultdict
from fractions import Fraction
from html.parser import HTMLParser


class R(random.Random):
    pass


class R2(random.Random):
    def __init__(self):
        super().__init__(1)
        self._index = 3


class S(io.StringIO):
    pass


class B(io.BytesIO):
    pass


class T(datetime.timedelta):
    pass


class D(decimal.Decimal):
    pass


class Pa(pathlib.PurePosixPath):
    pass


class J(json.JSONEncoder):
    def default(self, o):
        return "J"


class H(HTMLParser):
    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        print("tag", tag)


class E(OSError):
    pass


class C(Counter):
    pass


class O(OrderedDict):
    pass


class DD(defaultdict):
    pass


class F(Fraction):
    pass


class P:
    def __init__(self):
        self._index = 1


def store(xs, name, v):
    for x in xs:
        setattr(x, name, v)


r = R(1)
r2 = R2()
p = P()
store([r, p], "z" + "z", 5)
print(r.zz, p.zz, r.random(), r.randrange(10), r.choice([1, 2, 3]))
store([r2, p], "_ind" + "ex", 7)
print(r2._index, p._index, r2.random(), r2.sample([1, 2, 3, 4], 2))
setattr(r, "_st" + "ate", 8)
print(r._state, r.random())
print(S("text").read(), B(b"ab").read(), T(3).days, T(1) + T(2), D("1.5") + 1, Pa("a/b").name)
print(hasattr(r2, "_sta" + "te"), getattr(r2, "_in" + "dex"), hasattr(r, "_ran" + "dbelow"))
h = H()
h.feed("<b>x</b>")
print(J().encode([1, P()]), E(2, "no"), C("aab").most_common(1), O(a=1), DD(int)["x"], F(1, 2) + 1)
for o in [S("a"), T(1), D("1"), h, F(1, 3)]:
    store([o, p], "_che" + "ck", 4)
    store([o, p], "_check_clo" + "sed", 5)
    print(type(o).__name__, o._check, o._check_closed)


class Mine:
    def __init__(self):
        self._index = 4

    def _state(self):
        return "e"


def go(xs, v):
    for x in xs:
        setattr(x, "_ind" + "ex", v)
        print(x._index, getattr(x, "_ind" + "ex"), hasattr(x, "_st" + "ate"), end=" ")
    print()


d2 = R2()
go([d2, Mine(), d2], 9)
print(d2.random(), d2._index)
setattr(d2, "_st" + "ate", 5)
print(d2._state, d2.random())
# (vars(d2) is refused by now: tests/expect/dynamic/vars_set_later.py)
r3 = random.Random(3)
for k, v in vars(r3).items():
    print(k)
print(d2.random())
