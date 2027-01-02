# snakehead: mode=python
"""Every operation of an array.array whose type is known only as the program runs, on values of every kind."""

import array
import copy
import json


def A(c, *r):
    return array.array(c, r[0]) if r else array.array(c)


class I:
    def __index__(self):
        return 3


class F:
    def __float__(self):
        return 1.5


def t(label, f):
    try:
        r = f()
        print(label, "=>", repr(r))
    except BaseException as e:
        print(label, "!!", type(e).__name__, e)


for c in "bBhHiIlLqQfd":
    for v in ("x", None, 1.5, True, I(), F(), 10**30, -1, 300, 70000, 2**31 - 1):

        def g():
            a = A(c, [0])
            a[0] = v
            return a

        t(f"{c} {type(v).__name__} {v if not isinstance(v, (I, F)) else ''}", g)
a = A("i", [1, 2, 3])
for k in ("x", None, 1.5, True, I(), 10, -9, 2**70):
    kk = k if not isinstance(k, I) else "I"
    t(f"get {kk}", lambda: a[k])
    t(f"set {kk}", lambda: A("i", [1, 2, 3, 4]).__setitem__(k, 1))

    def d():
        b = A("i", [1, 2, 3, 4])
        del b[k]
        return b

    t(f"del {kk}", d)
for o in ([1], (1,), 1, 2.5, "a", None, b"a", A("i", [4]), A("h", [4]), A("d", [1.0]), range(2), I()):
    n = o if not isinstance(o, I) else "I"
    t(f"+ {n}", lambda: a + o)
    t(f"r+ {n}", lambda: o + a)
    t(f"* {n}", lambda: a * o)
    t(f"r* {n}", lambda: o * a)

    def ia():
        b = A("i", [1, 2])
        b += o
        return b

    def im():
        b = A("i", [1, 2])
        b *= o
        return b

    t(f"+= {n}", ia)
    t(f"*= {n}", im)
    t(f"== {n}", lambda: a == o)
    t(f"< {n}", lambda: a < o)
    t(f"in {n}", lambda: o in a)
    t(f"extend {n}", lambda: [b := A("i", [1, 2]), b.extend(o)])
    t(f"fromlist {n}", lambda: [b := A("i", [1, 2]), b.fromlist(o)])
    t(f"frombytes {n}", lambda: [b := A("i", [1, 2]), b.frombytes(o)])

    def ss():
        b = A("i", [1, 2])
        b[:] = o
        return b

    def s2():
        b = A("i", [1, 2])
        b[::2] = o
        return b

    t(f"[:]= {n}", ss)
    t(f"[::2]= {n}", s2)
    t(f"new i {n}", lambda: A("i", o))
    t(f"new d {n}", lambda: A("d", o))
    t(f"new code {n}", lambda: A(o))
    t(f"-{n}", lambda: a - o)
t("hash", lambda: hash(a))
t("call", lambda: a())
t("neg", lambda: -a)
t("int", lambda: int(a))
t("float", lambda: float(a))
t("bool", lambda: (bool(a), bool(A("i"))))
t("str", lambda: str(a))
t("fmt", lambda: f"{a}")
t("fmt2", lambda: f"{a:>30}")
t("%", lambda: "%s %r" % (a, a))
t("attr", lambda: a.foo)
t("typecode", lambda: (a.typecode, a.itemsize))
for m, args in (
    ("append", ()),
    ("append", (1, 2)),
    ("append", ("x",)),
    ("insert", (1,)),
    ("insert", ("x", 1)),
    ("insert", (1, "x")),
    ("pop", ("x",)),
    ("pop", (9,)),
    ("pop", (1, 2)),
    ("remove", ()),
    ("remove", (9,)),
    ("remove", ("x",)),
    ("index", ()),
    ("index", (9,)),
    ("index", (2, "x")),
    ("index", ("x",)),
    ("count", ()),
    ("count", ("x",)),
    ("count", (2.0,)),
    ("index", (2.0,)),
    ("remove", (2.0,)),
    ("reverse", (1,)),
    ("clear", (1,)),
    ("tolist", (1,)),
    ("tobytes", (1,)),
    ("frombytes", ()),
    ("frombytes", ("ab",)),
    ("frombytes", (b"abc",)),
    ("fromlist", ()),
    ("fromlist", ((1,),)),
    ("fromlist", ([1, "x"],)),
    ("extend", ()),
    ("extend", (1, 2)),
    ("byteswap", ()),
    ("__len__", ()),
    ("__copy__", ()),
    ("nosuch", ()),
):

    def g():
        b = A("i", [1, 2, 3])
        r = getattr(b, m)(*args)
        return r, b

    t(f"{m}{args}", g)
t("append kw", lambda: a.append(x=1))
t("pop empty", lambda: A("i").pop())
t("match", lambda: [1 for x in [a] if (lambda v: v)(x) is a])


def mt(v):
    match v:
        case [x, *r]:
            return x, r
        case _:
            return "no"


t("match", lambda: mt(a))
t("bytes", lambda: bytes(a))
t("bytearray", lambda: bytearray(a))
t("join", lambda: b"".join([a, b"x"]))
t("sum", lambda: sum(a))
t("max", lambda: max(a))
t("sorted", lambda: sorted(a, reverse=True))
t("list", lambda: list(a))
t("rev", lambda: list(reversed(a)))
t("unpack", lambda: [*a])
t("copy", lambda: copy.copy(a))
t("deepcopy", lambda: copy.deepcopy([a, a]))
t("vars", lambda: vars(a))
t("dir", lambda: hasattr(a, "__iadd__"))
t("next", lambda: next(a))
t("len", lambda: len(a))
t("b+", lambda: b"x" + a)
t("ba+", lambda: bytearray(b"x") + a)
t("b==", lambda: a == b"x")
t("round", lambda: round(a))
t("abs", lambda: abs(a))
t("int8", lambda: int.from_bytes(A("B", [1, 2]), "little"))
t("rangeassign", lambda: A("i", range(3)))
t("gen", lambda: A("i", (i for i in range(3))))
t("set", lambda: A("i", {1}))
t("dict", lambda: A("i", {1: 2}))
t("dset", lambda: {a: 1})
t(
    "ba==",
    lambda: (
        bytearray(b"\1\2") == A("b", [1, 2]),
        A("b", [1, 2]) == bytearray(b"\1\2"),
        A("b", [1, 2]) == b"\1\2",
        b"\1\2" == A("b", [1, 2]),
        bytearray(b"\1\2") < A("b", [1, 3]),
    ),
)


def bx():
    b = bytearray(b"ab")
    b += A("b", [1])
    b.extend(A("h", [2]))
    b[0:1] = A("b", [7, 7])
    return b, A("b", [7, 7]) in b, b.find(A("b", [1])), b.replace(A("b", [7]), b"Q")


t("ba ops", bx)


def two():
    x, y, z = a[:3]
    p, *q = a
    return x, y, z, p, q


t("two", two)


def growing():
    b = A("i", [1, 2])
    out = []
    for x in b:
        out.append(x)
        if len(b) < 5:
            b.append(x * 2)
    return out, b


t("growing", growing)


def partial():
    def g():
        yield 1
        yield 2
        raise KeyError("no")

    b = A("i")
    try:
        b.extend(g())
    except KeyError as e:
        return b, e


t("partial", partial)


class E:
    def __eq__(self, o):
        return o == 2

    def __hash__(self):
        return 1


t("eq obj", lambda: (a.index(E()), a.count(E()), E() in a))
t("json", lambda: json.dumps(a))
t(
    "typeis",
    lambda: (
        type(a).__name__,
        type(a).__module__,
        type(a) is type(a[:]),
        isinstance(a, list),
        isinstance(a, (bytes, bytearray)),
        repr(type(a)),
    ),
)
m = a.append
m(77)
print(a, a.pop.__name__)
